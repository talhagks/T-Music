import re,urllib.request,concurrent.futures as cf
F=["https://feeds.captivate.fm/full-disclosure/","https://rss.libsyn.com/shows/455667/destinations/3834246.xml","https://rss.libsyn.com/shows/570160/destinations/4933335.xml"]
def go(f):
    x=urllib.request.urlopen(urllib.request.Request(f,headers={'User-Agent':'Mozilla/5.0'}),timeout=30).read().decode("utf8","ignore"); o=[]
    for i in x.split("<item")[1:]:
        if re.search(r'<podcast:alternateEnclosure[^>]*type="(video/|application/[^"]*mpegurl)',i,re.I):
            o.append(re.search(r"<title>(.*?)</title>",i,re.S).group(1).strip()[:110])
    return o
with cf.ThreadPoolExecutor() as ex:
    for f,o in zip(F,ex.map(go,F)):
        print("S|"+f)
        for t in o[:22]: print("T|"+t)
