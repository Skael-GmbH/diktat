"""Verschlechtert saubere Sprecher-Aufnahmen (roh/*.wav + *.json mit text, roh/ aus FLEURS, wort/ aus `say`) in 16 Stufen nach wav/. Im Datenordner starten."""
import glob,json,os,re,subprocess,random
from concurrent.futures import ThreadPoolExecutor
random.seed(3); F=["ffmpeg","-v","error","-nostdin","-y"]
def run(a): 
    r=subprocess.run(F+a,capture_output=True,text=True)
    if r.returncode: print("FEHLER",a[-1],r.stderr[-200:])
def mean(p): return float(re.search(r"mean_volume: (-?[\d.]+)",subprocess.run(["ffmpeg","-nostdin","-hide_banner","-i",p,"-af","volumedetect","-f","null","-"],capture_output=True,text=True).stderr).group(1))
OUT=["-ar","16000","-ac","1","-c:a","pcm_s16le","-map_metadata","-1","-fflags","+bitexact","-flags:a","+bitexact"]
def noise(db,color="white"): # anoisesrc a=1: RMS je Farbe gemessen
    return color,db
BASE={c:None for c in("white","pink","brown")}
for c in BASE:
    run(["-f","lavfi","-i",f"anoisesrc=c={c}:a=0.5:d=60:r=16000:s=5"]+OUT+[f"roh/_{c}.wav"]); BASE[c]=mean(f"roh/_{c}.wav")
def mk(src,m,name,db,floor=-72,af="",bed=None,post="",codec=None):
    "Sprache auf Pegel db bringen, verfremden, Grundrauschen dazu"
    parts=[f"[0]volume={db-m}dB{','+af if af else ''}[s]"]; ins=["-i",src]; mix="[s]"; n=1
    for (b,lvl,bm) in ([("roh/_white.wav",floor,BASE["white"])] if floor else [])+([bed] if bed else []):
        ins+=["-stream_loop","-1","-i",b]; parts.append(f"[{n}]volume={lvl-bm}dB[n{n}]"); mix+=f"[n{n}]"; n+=1
    parts.append(f"{mix}amix=inputs={n}:duration=first:normalize=0{','+post if post else ''}[o]")
    tmp=f"wav/{name}.wav"
    if codec:
        t=f"wav/{name}.{codec[0]}"; run(ins+["-filter_complex",";".join(parts),"-map","[o]"]+codec[1]+[t]); run(["-i",t]+OUT+[tmp]); os.remove(t)
    else: run(ins+["-filter_complex",";".join(parts),"-map","[o]"]+OUT+[tmp])
sp=sorted(p for p in glob.glob("roh/*.wav") if "/_" not in p); M={p:mean(p) for p in sp+glob.glob("wort/*.wav")}
# Wortstuecke echter Sprecher: die lauteste halbe Sekunde, weich ausgeschnitten, mit 0,5 s Luft davor und danach
import array
for p in sp:
    r=subprocess.run(F+["-i",p]+OUT+["-f","s16le","-"],capture_output=True).stdout; a=array.array("h",r); w=8000
    at=max(range(0,len(a)-w,1600),key=lambda i:sum(x*x for x in a[i:i+w:4])); q=f"wort/Stueck-{os.path.basename(p)}"
    run(["-ss",str(at/16000),"-t","0.5","-i",p,"-af","afade=t=in:d=0.02,afade=t=out:st=0.48:d=0.02"]+OUT+[q]); M[q]=mean(q)
PAD="adelay=500,apad=pad_dur=0.5"
# Stimmengewirr aus vier anderen Sprechern
b=[p for p in sp if "/en" in p][:4]; run(sum([["-stream_loop","4","-i",p] for p in b],[])+["-filter_complex","amix=inputs=4:duration=shortest:normalize=0"]+OUT+["roh/_babble.wav"]); BB=mean("roh/_babble.wav")
W="afftfilt=real='hypot(re,im)*cos(random(0)*2*3.14)':imag='hypot(re,im)*sin(random(1)*2*3.14)':win_size=512:overlap=0.75"
C={"01-sauber":dict(db=-22),"02-leise":dict(db=-45),"03-sehrleise":dict(db=-58,floor=-78),"04-extremleise":dict(db=-68,floor=-86),
"05-telefon":dict(db=-24,post="highpass=f=300,lowpass=f=3400",codec=("tel.wav",["-ar","8000","-c:a","pcm_mulaw"])),"06-bluetooth":dict(db=-24,codec=("ogg",["-ar","8000","-c:a","libopus","-b:a","7k","-application","voip"])),
"07-hall":dict(db=-24,af="aecho=0.7:0.8:37|71|113|167|231|307|409:0.6|0.5|0.42|0.35|0.28|0.2|0.13"),"08-uebersteuert":dict(db=2),
"09-rauschen5dB":dict(db=-24,bed=("roh/_pink.wav",-29,BASE["pink"])),"10-brummlaerm0dB":dict(db=-24,bed=("roh/_brown.wav",-24,BASE["brown"])),"11-stimmengewirr6dB":dict(db=-24,bed=("roh/_babble.wav",-30,BB)),
"12-aussetzer":dict(db=-24,post="volume=0:enable='lt(mod(t,0.4),0.05)'"),"13-rauschsperre":dict(db=-24,floor=None,af="agate=threshold=0.02:ratio=9000:range=0:attack=5:release=60"),
"14-fluestern":dict(db=-45,af=W),"15-netzbrumm":dict(db=-28,post="dcshift=0.08",bed=("roh/_hum.wav",-30,-3.0)),"16-kind":dict(db=-24,af="asetrate=16000*1.35,aresample=16000,atempo=0.8")}
run(["-f","lavfi","-i","sine=f=50:r=16000:d=60","-af","volume=8"]+OUT+["roh/_hum.wav"]); hm=mean("roh/_hum.wav"); C["15-netzbrumm"]["bed"]=("roh/_hum.wav",-30,hm)
jobs=[(mk,(p,M[p],f"{c}__{os.path.basename(p)[:-4]}"),k) for p in sp for c,k in C.items()]
for p in glob.glob("wort/*.wav"):
    for c,k in {"20-wort-normal":dict(db=-22,af=PAD),"21-wort-leise":dict(db=-45,af=PAD),"22-wort-sehrleise":dict(db=-58,floor=-78,af=PAD),"23-wort-laerm5dB":dict(db=-24,af=PAD,bed=("roh/_pink.wav",-29,BASE["pink"]))}.items(): jobs.append((mk,(p,M[p],f"{c}__{os.path.basename(p)[:-4]}"),k))
with ThreadPoolExecutor(12) as x: list(x.map(lambda j:j[0](*j[1],**j[2]),jobs))
# Lange Diktate: je fuenf Saetze desselben Geschlechts mit 0,6 s Pause
for n,grp in enumerate([[p for p in sp if "/df" in p][:5],[p for p in sp if "/de" in p][:5]]):
    for c in("01-sauber","02-leise","03-sehrleise","09-rauschen5dB"):
        fl={"01-sauber":-72,"02-leise":-72,"03-sehrleise":-78,"09-rauschen5dB":-29}[c]; ins=[]; f=""
        for i,p in enumerate(grp): ins+=["-i",f"wav/{c}__{os.path.basename(p)[:-4]}.wav"]; f+=f"[{i}]atrim=start=0,asetpts=PTS-STARTPTS[a{i}];"
        nb="pink" if c[:2]=="09" else "white"
        f+="".join(f"anoisesrc=c={nb}:a=0.5:d=0.6:r=16000:s={i},volume={fl-BASE[nb]}dB,aformat=sample_fmts=fltp:channel_layouts=mono[g{i}];" for i in range(4))+"[a0][g0][a1][g1][a2][g2][a3][g3][a4]concat=n=9:v=0:a=1"
        run(ins+["-filter_complex",f]+OUT+[f"wav/30-lang-{c[3:]}__{n}.wav"]); json.dump({"text":" ".join(json.load(open(p[:-3]+"json"))["text"] for p in grp)},open(f"roh/lang{n}.json","w"))
# Kein Mensch: darf keinen Text geben
S={"null":"anullsrc=r=16000:cl=mono","weiss75":f"anoisesrc=c=white:a=0.5:r=16000,volume={-75-BASE['white']}dB","weiss60":f"anoisesrc=c=white:a=0.5:r=16000,volume={-60-BASE['white']}dB","weiss35":f"anoisesrc=c=white:a=0.5:r=16000,volume={-35-BASE['white']}dB","luefter":f"anoisesrc=c=brown:a=0.5:r=16000,volume={-35-BASE['brown']}dB","brumm":"sine=f=50:r=16000,volume=0.3",
"tippen":"aevalsrc='0.35*exp(-90*mod(t,0.23))*sin(2*PI*(1800+900*sin(7*t))*t)*gt(sin(t*1.7),-0.4)':s=16000","musik":"aevalsrc='0.12*(sin(2*PI*220*pow(2,floor(mod(t*2,8))/12)*t)+sin(2*PI*330*t)+sin(2*PI*440*pow(2,floor(mod(t,5))/12)*t))*(0.6+0.4*sin(2*PI*2*t))':s=16000","wind":f"anoisesrc=c=brown:a=0.5:r=16000,volume={-28-BASE['brown']}dB,tremolo=f=0.4:d=0.8"}
for k,v in S.items():
    for d in(3,20): run(["-f","lavfi","-i",v,"-t",str(d)]+OUT+[f"wav/40-stille-{k}__{d}s.wav"])
print(len(glob.glob("wav/*.wav")),"Dateien, Sekunden",sum(os.path.getsize(p)-44 for p in glob.glob("wav/*.wav"))//32000)
