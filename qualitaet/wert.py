import json,glob,re,sys,collections,unicodedata
def w(s): return re.sub(r"[^\w\s]"," ",s.lower().replace("ß","ss")).split()
def wer(a,b):
    d=list(range(len(b)+1))
    for i,x in enumerate(a,1):
        p,d[0]=d[0],i
        for j,y in enumerate(b,1): p,d[j]=d[j],min(d[j]+1,d[j-1]+1,p+(x!=y))
    return d[-1]
pre=sys.argv[1]; R={}
for f in glob.glob(f"/dev/shm/diktat-qual/{pre}-*.json"): R.update(json.load(open(f)))
G=collections.defaultdict(list)
for f,r in sorted(R.items()): G[f.split("__")[0]].append((f.split("__")[1][:-4],r))
for g,rs in sorted(G.items()):
    e=n=0; leer=[]; skip=sum(r.get("uebersprungen",0) for _,r in rs); weg=[k for k,r in rs if r.get("geloescht")]; lok=sum("lokal" in r.get("engine",[]) for _,r in rs); err=[r["fehler"] for _,r in rs if "fehler" in r]
    if g<"20" or g[:2]=="30":
        en=ne=0
        for k,r in rs:
            t=w(json.load(open(f"/dev/shm/diktat-qual/roh/{'lang'+k if g[:2]=='30' else k}.json"))["text"]); x=wer(t,w(r["text"]))
            if k[:2]=="en": en+=x; ne+=len(t)
            else: e+=x; n+=len(t)
            if len(w(r["text"]))<len(t)*.5: leer.append(f"{k}:{len(w(r['text']))}/{len(t)}")
        print(f"{g:24} Fehler de {100*e/max(1,n):5.1f}%"+(f" en {100*en/ne:5.1f}%" if ne else ""),f"| uebersprungen {skip} geloescht {len(weg)} lokal {lok} | halb leer: {' '.join(leer) or '-'}",err[:1] or "")
    elif g<"30": print(f"{g:24} {len(rs)} Woerter, leer {sum(not w(r['text']) for _,r in rs)} (uebersprungen {skip}, geloescht {len(weg)}) |"," ".join(f"{k}={r['text'][:14]!r}" for k,r in rs if "Stueck" not in k)[:330])
    else: print(f"{g:24}"," ".join(f"{k}: {r['text'][:50]!r}" for k,r in rs),"uebersprungen",skip)
if len(sys.argv)>2:
    for f,r in sorted(R.items()):
        if f.startswith("30"): print(f,"Schnitte",r["cuts"],"Sprechzeit",[round(v,1) for v in r["voiced"]])
