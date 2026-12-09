#!/usr/bin/env python3
"""Reads the supplied crop locally. Emits geometric evidence only, never pixels or non-allowlisted text."""
import sys
from statistics import median
from PIL import Image
img=Image.open(sys.argv[1]).convert("RGB")
if img.size!=(1200,280): raise SystemExit("not the supplied dimensions; not scored")
p=img.load()
def edge(x):
    return median(sum(abs(a-b) for a,b in zip(p[x,y],p[x+1,y]))/3 for y in range(15,183))
outer=[max(range(lo,hi),key=edge) for lo,hi in ((525,540),(1000,1015))]
# The part of the label below the occluding card: neutral/dark rounded run.
x0,x1=700,840; y0,y1=200,224
coords=[(x,y) for y in range(y0,y1) for x in range(x0,x1) if max(p[x,y])<80 and max(p[x,y])-min(p[x,y])<15]
X=[k[0] for k in coords];Y=[k[1] for k in coords]
label=(min(X),max(X),min(Y),max(Y))
print("outer edge transitions",outer,"span",outer[1]-outer[0],"center",(outer[0]+outer[1])/2)
print("dark-label visible bound",label,"width",max(X)-min(X)+1,"center",(min(X)+max(X))/2)
print("No original or derivative image stored.")
