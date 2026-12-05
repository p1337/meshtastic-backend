#!/usr/bin/env python3
"""Build the opaque iOS icon; the midpoint between wheel axles is exactly (512,512)."""
import math, struct, zlib, pathlib
N=1024
S=3
W=N*S
pixels=bytearray(W*W)
# Geometry traced from the supplied side-view road bike proportions.
def xy(x,y): return ((512+(x-369.5)*1.36)*S,(512+(y-817)*1.36)*S)
def poly(points):
    p=[xy(*v) for v in points]
    for y in range(max(0,int(min(v[1] for v in p))),min(W,int(max(v[1] for v in p))+1)):
        xs=[]
        for (x1,y1),(x2,y2) in zip(p,p[1:]+p[:1]):
            if (y1<=y+.5<y2) or (y2<=y+.5<y1):
                xs.append(x1+(y+.5-y1)*(x2-x1)/(y2-y1))
        xs.sort()
        for a,b in zip(xs[::2],xs[1::2]):
            l=max(0,math.ceil(a-.5)); r=min(W,math.ceil(b-.5))
            if r>l: pixels[y*W+l:y*W+r]=b'\xff'*(r-l)
def ring(cx,cy,r,inner=0):
    x,y=xy(cx,cy); r*=1.36*S; inner*=1.36*S
    for j in range(max(0,int(y-r)),min(W,int(y+r)+1)):
        dy=j+.5-y
        if abs(dy)>=r: continue
        d=math.sqrt(r*r-dy*dy)
        a=max(0,math.ceil(x-d-.5)); b=min(W,math.ceil(x+d-.5))
        if abs(dy)<inner:
            q=math.sqrt(inner*inner-dy*dy)
            c=max(a,math.ceil(x-q-.5)); e=min(b,math.ceil(x+q-.5))
            if c>a: pixels[j*W+a:j*W+c]=b'\xff'*(c-a)
            if b>e: pixels[j*W+e:j*W+b]=b'\xff'*(b-e)
        elif b>a: pixels[j*W+a:j*W+b]=b'\xff'*(b-a)
def line(a,b,w):
    dx=b[0]-a[0];dy=b[1]-a[1];m=math.hypot(dx,dy);u=-dy*w/(2*m);v=dx*w/(2*m)
    poly([(a[0]+u,a[1]+v),(b[0]+u,b[1]+v),(b[0]-u,b[1]-v),(a[0]-u,a[1]-v)])
    ring(*a,w/2);ring(*b,w/2)
# Aero rims, sparse spokes and hubs.
for cx in (204,535):
    ring(cx,817,114,89)
    for k in range(12):
        t=k*math.pi/6
        line((cx,817),(cx+89*math.cos(t),817+89*math.sin(t)),1.6)
    ring(cx,817,9)
# Aero frame, fork, seatpost, saddle and drop bars.
poly([(276,668),(466,654),(482,668),(469,681),(300,680),(324,800),(349,830),(329,850),(302,790)])
poly([(460,662),(483,672),(489,698),(354,848),(330,835),(441,698)])
poly([(284,717),(302,737),(215,824),(197,813)])
poly([(204,807),(340,828),(350,849),(205,827)])
poly([(467,681),(489,678),(544,817),(526,822),(500,775)])
poly([(260,607),(276,609),(295,669),(277,674)])
poly([(232,596),(249,594),(276,597),(310,598),(313,602),(293,607),(275,606),(264,613),(250,606),(232,601)])
poly([(460,636),(489,632),(505,637),(502,648),(464,655)])
for a,b,w in [((499,640),(528,641),11),((528,641),(551,630),12),((551,630),(546,646),10),((527,641),(529,661),9),((529,661),(517,675),9),((517,675),(486,684),10),((549,644),(550,671),5)]:
    line(a,b,w)
ring(339,842,34,22);ring(339,842,12)
line((339,842),(397,850),12);line((391,850),(409,850),5)
line((204,817),(339,808),2.5);line((204,830),(339,875),2.5)
# Box filter antialiasing, opaque RGB, flat orange with black silhouette.
orange=(255,146,0)
raw=bytearray()
for y in range(N):
    raw.append(0)
    for x in range(N):
        k=sum(pixels[(y*S+j)*W+x*S+i] for j in range(S) for i in range(S))
        f=1-k/(255*S*S)
        raw.extend(round(c*f) for c in orange)
def chunk(tag,data):
    return struct.pack('>I',len(data))+tag+data+struct.pack('>I',zlib.crc32(tag+data)&0xffffffff)
png=b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',N,N,8,2,0,0,0))+chunk(b'IDAT',zlib.compress(raw,9))+chunk(b'IEND',b'')
out=pathlib.Path(__file__).resolve().parents[1]/'Sources/Assets.xcassets/AppIcon.appiconset/app-icon-1024.png'
out.write_bytes(png)
print(f'Generated {out}: {N}x{N}; wheel axle midpoint (512,512)')
