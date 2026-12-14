import Foundation

/// 每个暂存面板只解码一页。快速换项时，已取消的请求在开始读取前就退出。
actor TrayPreviewReader {
    typealias Render = (FolderLocalFile, Int) -> FolderFilePage?
    private let render: Render

    init(render: @escaping Render = FolderFilePage.render) {
        self.render = render
    }

    func file(for item: FileTrayItem) -> FolderLocalFile? {
        let url = item.url
        guard !Task.isCancelled, FolderFileLimits.extensions.contains(url.pathExtension.lowercased()),
              FolderLocalIO.isLocal(url) else { return nil }
        return try? FolderLocalIO.withoutDownloads {
            // 先固定对象，再用同一份属性核对暂存身份并生成内容快照。不能按路径重新认领。
            let fd = open(url.path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
            guard fd >= 0 else { return nil }
            defer { close(fd) }
            var info = stat()
            var volume = statfs()
            guard fstatfs(fd, &volume) == 0,
                  volume.f_flags & UInt32(MNT_LOCAL | MNT_AUTOMOUNTED) == UInt32(MNT_LOCAL),
                  fstat(fd, &info) == 0, item.matches(info), info.st_nlink == 1,
                  let file = FolderLocalFile(listed: url, attributes: info), file.isCurrent else { return nil }
            return file
        }
    }

    func page(of file: FolderLocalFile, number: Int) -> FolderFilePage? {
        guard !Task.isCancelled, let page = render(file, number),
              !Task.isCancelled, file.isCurrent else { return nil }
        return page
    }
}
