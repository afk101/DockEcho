#import <Foundation/Foundation.h>
#import <CoreServices/CoreServices.h>
#import <dlfcn.h>
#import <errno.h>
#import <servers/bootstrap.h>
#import <sys/stat.h>

// Diagnostic only. Do not resolve or print bookmarks, list any filenames, or change a list.
int main(int argc, const char **argv) {
    @autoreleasepool {
        BOOL denied = argc == 2 && strcmp(argv[1], "denied") == 0;
        if (argc != 2 || (!denied && strcmp(argv[1], "normal") != 0)) return 2;
        mach_port_t port = MACH_PORT_NULL;
        kern_return_t lookup = bootstrap_look_up(bootstrap_port, "com.apple.coreservices.sharedfilelistd.xpc", &port);
        if (MACH_PORT_VALID(port)) mach_port_deallocate(mach_task_self(), port);

        NSString *archive = [NSHomeDirectory() stringByAppendingPathComponent:
            @"Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments/com.microsoft.vscode.sfl4"];
        struct stat info;
        int fileStatus = stat(archive.fileSystemRepresentation, &info) == 0 ? 0 : errno;

        // Exported on the tested system, but not declared by the public SharedFileList header.
        CFStringRef *symbol = dlsym(RTLD_DEFAULT, "kLSSharedFileListApplicationRecentDocuments");
        LSSharedFileListRef list = symbol ? LSSharedFileListCreate(NULL, *symbol, CFSTR("com.microsoft.VSCode")) : NULL;
        CFArrayRef snapshot = list ? LSSharedFileListCopySnapshot(list, NULL) : NULL;
        CFTypeRef capacity = list ? LSSharedFileListCopyProperty(list, kLSSharedFileListRecentItemsMaxAmount) : NULL;
        NSString *limit = capacity && CFGetTypeID(capacity) == CFNumberGetTypeID()
            ? [(__bridge NSNumber *)capacity stringValue] : @"unavailable";
        const char *state = !snapshot ? "nil" : (CFArrayGetCount(snapshot) ? "nonempty" : "empty");
        printf("%s: service=%d stat_errno=%d handle=%s snapshot=%s max=%s\n",
               argv[1], lookup, fileStatus, list ? "yes" : "no", state, limit.UTF8String);
        if (capacity) CFRelease(capacity);
        if (snapshot) CFRelease(snapshot);
        if (list) CFRelease(list);

        if (denied) return lookup != KERN_SUCCESS && (fileStatus == EPERM || fileStatus == EACCES) ? 0 : 1;
        return lookup == KERN_SUCCESS ? 0 : 1;
    }
}
