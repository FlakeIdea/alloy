# Checks what the decoders produced. Usage: analyze.py aac <pcm16 file> <rate> | wma <float32 file> <reference pcm16>
import sys, struct, math
def s16(path):
    b=open(path,"rb").read(); n=len(b)//2
    return list(struct.unpack("<%dh"%n, b[:n*2]))
def f32(path):
    b=open(path,"rb").read(); n=len(b)//4
    return list(struct.unpack("<%df"%n, b[:n*4]))
def freq(x, rate):
    # zero crossings (upward) over the middle of the signal
    x=x[len(x)//4: 3*len(x)//4]; c=sum(1 for i in range(1,len(x)) if x[i-1]<0<=x[i])
    return c*rate/len(x)
def rms(x): return math.sqrt(sum(v*v for v in x)/max(1,len(x)))
if sys.argv[1]=="aac":
    d=s16(sys.argv[2]); rate=int(sys.argv[3]); L=d[0::2]; R=d[1::2]
    print(f"frames={len(L)} seconds={len(L)/rate:.2f} left: {freq(L,rate):.1f} Hz rms {rms(L):.0f}  right: {freq(R,rate):.1f} Hz rms {rms(R):.0f}  (made as 440 Hz / 660 Hz, rms 8485)")
else:
    d=[max(-32768,min(32767,int(round(v*32768)))) for v in f32(sys.argv[2])]; ref=s16(sys.argv[3])
    print(f"decoded samples={len(d)} peak={max(abs(v) for v in d) if d else 0} rms={rms(d):.0f}; Windows reference samples={len(ref)} rms={rms(ref):.0f}")
    best=(-2,0)
    for lag in range(-8192, 8193, 2):   # stereo: even lags only
        a=d[max(0,lag):]; b=ref[max(0,-lag):]; n=min(len(a),len(b))
        if n<4000: continue
        a=a[:n]; b=b[:n]; den=math.sqrt(sum(v*v for v in a)*sum(v*v for v in b))
        if den==0: continue
        c=sum(p*q for p,q in zip(a,b))/den
        if c>best[0]: best=(c,lag,n)
    c,lag,n=best
    a=d[max(0,lag):][:n]; b=ref[max(0,-lag):][:n]
    diff=[abs(p-q) for p,q in zip(a,b)]
    print(f"best match with Windows' own output: correlation {c:.5f} at offset {lag//2} frames over {n//2} frames; largest difference {max(diff)} of 32768, average {sum(diff)/len(diff):.2f}")
