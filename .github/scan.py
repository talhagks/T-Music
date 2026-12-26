import time,json,re,urllib.request,urllib.parse,concurrent.futures as cf,email.utils as eu
def get(u,n=None,t=25):
    r=urllib.request.urlopen(urllib.request.Request(u,headers={'User-Agent':'Mozilla/5.0 podcast-scan'}),timeout=t); return r.read(n) if n else r.read()
shows={}
def add(rs):
    for r in rs:
        if r.get('feedUrl'): shows.setdefault(r['feedUrl'],(r['collectionName'],r.get('primaryGenreName','')))
terms=['SmartLess', "Conan O'Brien Needs A Friend", 'Call Her Daddy', 'Armchair Expert', 'Club Shay Shay', 'IMPAULSIVE', 'This Past Weekend Theo Von', 'Good Hang with Amy Poehler', 'New Heights', 'Happy Sad Confused', 'Hot Ones', 'Lex Fridman', 'Modern Wisdom', 'Drink Champs', 'Million Dollaz Worth of Game', 'The Joe Budden Podcast', 'All the Smoke', 'WTF Marc Maron', 'On Purpose Jay Shetty', 'Therapuss', 'Table Manners Jessie Ware', 'Dish podcast', 'Off Menu', 'Shawn Ryan Show', 'Flagrant', '2 Bears 1 Cave', "Your Mom's House", 'Zane Lowe Interview', 'Broken Record', 'Rick Rubin Tetragrammaton', 'Questlove Supreme', 'The Howie Mandel', 'Inside of You Michael Rosenbaum', 'Literally Rob Lowe', "Dinner's On Me", 'Kill Tony', 'The Breakfast Club', "Sway's Universe", 'Rolling Stone interview', 'Talk Easy', 'Where Everybody Knows Your Name', 'Fly on the Wall', 'High Performance podcast', 'Louis Theroux podcast', 'Begin Again Davina', 'Happy Place Fearne Cotton', 'The Rest Is Entertainment', 'Las Culturistas', 'Wild Ride Steve-O', 'Bertcast', 'Rock star interview', 'celebrity interview', 'celebrity interview video', 'actor interview video', 'musician interview video', 'hip hop interview video', 'talk show video', 'ünlülerle sohbet', 'ünlü konuk', 'röportaj video', 'Mesut Süre', 'Katarsis', 'Fatih Altaylı']
for t in terms:
    for c in ("US",):
        time.sleep(2.5)
        try: add(json.loads(get("https://itunes.apple.com/search?"+urllib.parse.urlencode(dict(media="podcast",term=t,country=c,limit=25))))["results"])
        except Exception as e: print("search",t,c,e)
for c in ("us","tr","gb","ca","au"):
    try:
        ids=[x["id"]["attributes"]["im:id"] for x in json.loads(get(f"https://itunes.apple.com/{c}/rss/toppodcasts/limit=200/json"))["feed"]["entry"]]
        for i in range(0,len(ids),100): add(json.loads(get("https://itunes.apple.com/lookup?id="+",".join(ids[i:i+100])))["results"])
    except Exception as e: print("top",c,e)
print("shows",len(shows))
def scan(f):
    try: x=get(f.replace("http://","https://"),12_000_000).decode("utf8","ignore")
    except Exception: return None
    items=x.split("<item")[1:]; v=0;last=None;kind=""
    for i in items:
        a=re.search(r'<enclosure[^>]*type="video',i); b=re.search(r'<podcast:alternateEnclosure[^>]*type="(video/|application/[^"]*mpegurl)',i,re.I)
        if a or b:
            v+=1; kind="ek" if b else "ana"
            d=re.search(r"<pubDate>(.*?)</pubDate>",i)
            try:
                d=eu.parsedate_to_datetime(d.group(1)).date().isoformat(); last=max(last or d,d)
            except Exception: pass
    l=re.search(r"<language>(.*?)</language>",x)
    return (last or "",v,len(items),kind,l.group(1) if l else "",shows[f],f) if v else None
with cf.ThreadPoolExecutor(40) as ex: out=[r for r in ex.map(scan,shows) if r]
out=sorted(out,key=lambda r:r[0],reverse=True); print("video",len(out))
for r in out[:260]: print("R|"+"|".join([r[0],f"{r[1]}/{r[2]}",r[3],r[4],r[5][0][:70],r[5][1],r[6]]))
