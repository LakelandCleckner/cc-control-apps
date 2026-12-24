import zipfile,json,re,sys,glob,collections
J=sys.argv[1]; out=sys.argv[2]
lang={}; aff={}; gems={}
def loadj(b):
    try: return json.loads(b.decode('utf-8-sig'))
    except Exception:
        try: return json.loads(re.sub(r'//.*','',b.decode('utf-8-sig')))
        except Exception: return None
for f in sorted(glob.glob(J+'/*.jar')):
    z=zipfile.ZipFile(f)
    for n in z.namelist():
        m=re.match(r'assets/([^/]+)/lang/en_us\.json$',n)
        if m:
            d=loadj(z.read(n))
            if isinstance(d,dict): lang.update({k:v for k,v in d.items() if isinstance(v,str)})
        m=re.match(r'data/([^/]+)/affixes/(.+)\.json$',n)
        if m:
            d=loadj(z.read(n))
            if isinstance(d,dict) and 'type' in d: aff[m.group(1)+':'+m.group(2)]=(d,f)
        m=re.match(r'data/([^/]+)/gems/(.+)\.json$',n)
        if m:
            d=loadj(z.read(n))
            if isinstance(d,dict) and 'bonuses' in d: gems[m.group(1)+':'+m.group(2)]=d
types=collections.Counter(d['type'] for d,_ in aff.values())
print(len(lang),len(aff)); print(types)
print('gems',len(gems))
json.dump({'lang':lang,'aff':{k:v[0] for k,v in aff.items()},'gems':gems},open(out,'w'))
