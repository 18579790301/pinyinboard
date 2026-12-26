import struct, math, sys

def load(path="lm.bin"):
    t={}
    with open(path,"rb") as f:
        assert f.read(4)==b"PBLM"
        ver=struct.unpack("<B",f.read(1))[0]
        n=struct.unpack("<I",f.read(4))[0]
        for _ in range(n):
            prev,k=struct.unpack("<IB",f.read(5))
            row={}
            for _ in range(k):
                nx,q=struct.unpack("<Ib",f.read(5))
                row[nx]=q/30.0
            t[prev]=row
    return t

LM=load()
UNK=-3.6
def score(s):
    tot=0.0; parts=[]
    for a,b in zip(s,s[1:]):
        r=LM.get(ord(a))
        v=r.get(ord(b)) if r else None
        if v is None: v=UNK
        parts.append(f"{a}{b}:{v:.2f}")
        tot+=v
    return tot, tot/max(1,len(s)-1), parts

tests=["你是谁避免","你是谁部门","你是傻逼吗","你说什么吗","你说的吗","你是不是吗",
       "我的输入法","我的杀人犯","味道输入","我的输入","年轻设备","年轻随便","年轻身边","你年轻吧",
       "不正经","不证据","今天天气很好","我要去北京"]
for s in tests:
    tot,avg,_=score(s)
    print(f"{s}\t总{tot:6.2f}\t均{avg:5.2f}")
