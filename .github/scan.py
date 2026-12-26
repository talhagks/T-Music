import sys,json,re,html,urllib.request,concurrent.futures as cf,email.utils as eu
def req(u,h={},t=12): return urllib.request.urlopen(urllib.request.Request(u,headers={'User-Agent':'Mozilla/5.0',**h}),timeout=t)
P=r'<podcast:alternateEnclosure[^>]*type="(?:video/|application/[^"]*mpegurl)[^>]*>(.*?)</podcast:alternateEnclosure>'
L=[]
for g in sys.argv[1:]:
    e=json.loads(req(f"https://itunes.apple.com/us/rss/toppodcasts/limit=200/genre={g}/json").read())["feed"]["entry"]
    ids=[x["id"]["attributes"]["im:id"] for x in e]; feed={}
    for i in range(0,len(ids),100):
        for r in json.loads(req("https://itunes.apple.com/lookup?id="+",".join(ids[i:i+100])).read())["results"]: feed[str(r.get("collectionId"))]=r
    L+=[(g,k,feed[a]) for k,a in enumerate(ids,1) if a in feed and feed[a].get("feedUrl")]
print("N|",sys.argv[1:],len(L))
def scan(a):
    g,k,r=a
    try: x=req(r["feedUrl"].replace("http://","https://")).read(25_000_000).decode("utf8","ignore")
    except Exception: return None
    it=x.split("<item")[1:]; v=[]
    for i in it:
        m=re.search(P,i,re.I|re.S); u=re.search(r'uri="([^"]+)',m.group(1)) if m else re.search(r'<enclosure(?=[^>]*type="video)[^>]*url="([^"]+)',i)
        if u:
            d=re.search(r"<pubDate>(.*?)</pubDate>",i)
            try: d=eu.parsedate_to_datetime(d.group(1)).date().isoformat()
            except Exception: d=""
            v.append((d,re.search(r"<title>(.*?)</title>",i,re.S).group(1).strip()[:80],html.unescape(u.group(1))))
    if not v: return None
    v.sort(reverse=True)
    try: q=req(v[0][2],{'Range':'bytes=0-300'}); ok=str(q.status)
    except Exception as ex: ok=str(ex)[:25]
    return f"R|{r['primaryGenreName']}|{g}#{k}|{r['collectionName'][:60]}|{len(v)}/{len(it)}|{v[0][0]}|{ok}|"+" ~ ".join(re.sub(r"<!\[CDATA\[|\]\]>","",t[1])[:55] for t in v[:3])
with cf.ThreadPoolExecutor(48) as ex:
    for o in ex.map(scan,L):
        if o: print(o)
