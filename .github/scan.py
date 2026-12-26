import json,re,html,urllib.request,concurrent.futures as cf
def req(u,h={},t=20): return urllib.request.urlopen(urllib.request.Request(u,headers={'User-Agent':'Mozilla/5.0',**h}),timeout=t)
P=r'<podcast:alternateEnclosure[^>]*type="(?:video/|application/[^"]*mpegurl)[^>]*>(.*?)</podcast:alternateEnclosure>'
e=json.loads(req("https://itunes.apple.com/us/rss/toppodcasts/limit=200/json").read())["feed"]["entry"]
ids=[(x["id"]["attributes"]["im:id"],x["im:name"]["label"]) for x in e]
feed={}
for i in range(0,len(ids),100):
    for r in json.loads(req("https://itunes.apple.com/lookup?id="+",".join(a for a,_ in ids[i:i+100])).read())["results"]: feed[str(r.get("collectionId"))]=r.get("feedUrl")
def scan(a):
    k,(id,name)=a; f=feed.get(id)
    if not f: return k,name,None,0,[]
    try: x=req(f.replace("http://","https://")).read(25_000_000).decode("utf8","ignore")
    except Exception as ex: return k,name,None,0,[str(ex)[:40]]
    it=x.split("<item")[1:]; v=[]
    for i in it:
        m=re.search(P,i,re.I|re.S); u=re.search(r'uri="([^"]+)',m.group(1)) if m else re.search(r'<enclosure(?=[^>]*type="video)[^>]*url="([^"]+)',i)
        if u: v.append((re.search(r"<title>(.*?)</title>",i,re.S).group(1).strip()[:90],html.unescape(u.group(1))))
    ok=""
    if v:
        try: r=req(v[0][1],{'Range':'bytes=0-300'}); ok=f"{r.status} {r.headers.get('content-type')}"
        except Exception as ex: ok=str(ex)[:50]
    return k,name,len(v),len(it),[ok]+[t for t,_ in v[:8]]
print("T|toplam",len(ids))
with cf.ThreadPoolExecutor(40) as ex:
    for k,n,v,c,t in ex.map(scan,enumerate(ids,1)):
        if k<=20 or v: print(f"R|{k}|{n}|{v}/{c}|{t[0] if t else ''}")
        for y in t[1:]: print("  T|"+y)
