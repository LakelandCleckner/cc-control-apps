import json,re,sys
r=json.load(open(sys.argv[1])); L=r['lang']; A=r['aff']
VATTR={'generic.armor':'Armor','generic.armor_toughness':'Armor Toughness','generic.attack_damage':'Attack Damage','generic.attack_knockback':'Attack Knockback','generic.attack_speed':'Attack Speed','generic.burning_time':'Burning Time','generic.gravity':'Gravity','generic.knockback_resistance':'Knockback Resistance','generic.luck':'Luck','generic.max_health':'Max Health','generic.movement_speed':'Speed','generic.oxygen_bonus':'Oxygen Bonus','generic.safe_fall_distance':'Safe Fall Distance','generic.step_height':'Step Height','player.block_interaction_range':'Block Interaction Range','player.entity_interaction_range':'Entity Interaction Range','player.submerged_mining_speed':'Submerged Mining Speed'}
VEFF={'speed':'Speed','slowness':'Slowness','haste':'Haste','mining_fatigue':'Mining Fatigue','strength':'Strength','instant_health':'Instant Health','instant_damage':'Instant Damage','jump_boost':'Jump Boost','nausea':'Nausea','regeneration':'Regeneration','resistance':'Resistance','fire_resistance':'Fire Resistance','water_breathing':'Water Breathing','invisibility':'Invisibility','blindness':'Blindness','night_vision':'Night Vision','hunger':'Hunger','weakness':'Weakness','poison':'Poison','wither':'Wither','health_boost':'Health Boost','absorption':'Absorption','saturation':'Saturation','glowing':'Glowing','levitation':'Levitation','luck':'Luck','unluck':'Bad Luck','slow_falling':'Slow Falling','conduit_power':'Conduit Power','dolphins_grace':"Dolphin's Grace",'bad_omen':'Bad Omen','hero_of_the_village':'Hero of the Village','darkness':'Darkness','wind_charged':'Wind Charged','weaving':'Weaving','oozing':'Oozing','infested':'Infested'}
PCT={'crit_chance','crit_damage','dodge_chance','life_steal','overheal','prot_shred','armor_shred','current_hp_damage','healing_received','arrow_damage','arrow_velocity','draw_speed','mining_speed','experience_gained','projectile_damage','cooldown_reduction','spell_resist','cast_time_reduction'}
def cap(s): return ' '.join(w[:1].upper()+w[1:] for w in re.split(r'[_ ]',s))
def tr(*keys,fb=None):
    for k in keys:
        if k in L and '%' not in L[k]: return L[k]
    return fb
def tp(*keys,fb=None):
    for k in keys:
        if k in L: return L[k]
    return fb
def attrname(a):
    ns,p=a.split(':',1)
    if ns=='minecraft': return VATTR.get(p,cap(p.split('.')[-1]))
    return tr(a,f'attribute.name.{ns}.{p}',f'attribute.{ns}.{p}',f'attribute.name.{p}',f'{ns}.attribute.{p}',f'attribute.{ns}.name.{p}',fb=cap(p.split('.')[-1]))
def effname(e):
    ns,p=e.split(':',1)
    if ns=='minecraft': return VEFF.get(p,cap(p))
    return tr(f'effect.{ns}.{p}',fb=cap(p))
def rng(v):
    if isinstance(v,(int,float)): return [v,v]
    if isinstance(v,dict) and 'min' in v:
        mn=v['min']
        mx=v['max'] if 'max' in v else mn+v.get('steps',0)*v.get('step',0)
        return [mn,mx]
    return None
def stp(v): return v.get('step',0) if isinstance(v,dict) else 0
def rk(r): return r.split(':')[-1]
# value spec: [min,max,scale,mode] mode: n=number, r=roman (amp), s=seconds
def per_rarity(d,fn):
    out={}
    vals=d.get('values')
    if isinstance(vals,dict):
        for rr,v in vals.items():
            x=fn(v)
            if x is not None: out[rk(rr)]=x
    return out
res={}
def put(id,d,tpl,vals=None,extra=None):
    nm=tr('affix.'+id,fb=cap(id.split('/')[-1]))
    e={'n':nm,'d':tpl}
    if vals: e['v']=vals
    res[id]=e
for id,d in A.items():
    t=d['type'].split(':')[-1]; tt=d['type']
    try:
        if t=='attribute':
            a=d['attribute']; op=d.get('operation','add_value').lower(); p=a.split(':')[-1]
            pct = op!='add_value' or p in PCT
            sign='+'
            put(id,d,f"%s{'%%' if pct else ''} {attrname(a)}",per_rarity(d,lambda v:[[*rng(v),100 if pct else 1,'s',stp(v)]] if rng(v) else None))
        elif t in('mob_effect','spell_effect'):
            tg=d.get('target','').lower()
            head=tp(f'affix.apotheosis.target.{tg}',f'affix.irons_apothic.target.{tg}',fb='Grants %s')
            en=effname(d['mob_effect'])
            def f(v):
                du=rng(v.get('duration',0)); am=rng(v.get('amplifier',0)) or [0,0]
                x=[[*am,1,'r',stp(v.get('amplifier'))],[*du,0.05,'n',stp(v.get('duration'))]]
                return x
            cd=None
            for v in (d.get('values') or {}).values():
                if isinstance(v,dict) and v.get('cooldown'): cd=v['cooldown']
            tpl=head.replace('%s',en+' %s for %ss',1)+(f" [cooldown {cd/20:g}s]" if cd else '')+(' [stacking]' if d.get('stack_on_reapply') else '')
            put(id,d,tpl,per_rarity(d,f))
        elif t=='damage_reduction':
            put(id,d,f"{cap(d['damage_type'])} damage taken is reduced by %s%%",per_rarity(d,lambda v:[[*rng(v),100,'n',stp(v)]]))
        elif t=='enchantment':
            e=d['enchantment']; ns,p=e.split(':',1)
            put(id,d,f"+%s levels of {tr(f'enchantment.{ns}.{p}',fb=cap(p))}",per_rarity(d,lambda v:[[*rng(v),1,'i',stp(v)]]))
        elif t=='attribute_toggle':
            put(id,d,tp('affix.'+id+'.desc',fb='Toggleable bonus').replace('%s','a key'))
        elif t in('spell_trigger',):
            sp=d['spell']; ns,p=sp.split(':',1); tg=d.get('trigger','').lower(); self_=d.get('target','')=='SELF'
            head=tp(f'affix.irons_apothic.trigger.{tg}'+('.self' if self_ else ''),fb='Casts %s')
            def f(v):
                return [[*rng(v.get('level',1)),1,'i',stp(v.get('level'))]]
            cd=None
            for v in (d.get('values') or {}).values():
                if isinstance(v,dict) and v.get('cooldown'): cd=v['cooldown']
            put(id,d,head.replace('%s',tr(f'spell.{ns}.{p}',fb=cap(p))+' (level %s)')+(f" [cooldown {cd/20:g}s]" if cd else ''),per_rarity(d,f))
        elif t=='imbued_spell_trigger':
            tg=d.get('trigger','').lower(); self_=d.get('target','')=='SELF'
            put(id,d,tr(f'affix.irons_apothic.trigger_imbued.{tg}'+('.self' if self_ else ''),fb="Casts the imbued spell"))
        elif t in('spell_level','mana_cost'):
            sc=d.get('school','none'); ns,p=sc.split(':',1) if ':' in sc else ('irons_spellbooks',sc)
            sn=tr(f'school.{ns}.{p}',f'affix.irons_apothic.school.{p}',fb=cap(p))
            if t=='spell_level': put(id,d,f"{sn} spells cast will be %s level(s) higher",per_rarity(d,lambda v:[[*rng(v.get('level',1)),1,'i',stp(v.get('level'))]]))
            else: put(id,d,f"{sn} spells cast with this weapon cost %s%% less mana",per_rarity(d,lambda v:[[*rng(v),100,'n',stp(v)]]))
        else:
            # generic: lang .desc template, values filled in order
            desc=None
            for k in ('affix.'+id+'.desc','affix.'+id+'.desc.weapon','affix.'+d['type'].replace(':','.').replace('apotheosis.','apotheosis:')+'.desc'):
                if k in L: desc=L[k]; break
            if desc is None:
                base=d['type'].split(':')[-1]
                for k in L:
                    if k.endswith('/'+base+'.desc') or k.endswith('.'+base+'.desc'): desc=L[k]; break
            if desc is None: desc=cap(t)
            slots=re.findall(r'%s(%%)?',desc)
            def f(v):
                if isinstance(v,list) and v and isinstance(v[0],dict) and 'x' in v[0]:
                    return [[v[0]['x'],v[0]['x'],1,'i'],[v[0]['y'],v[0]['y'],1,'i']]
                parts=[]
                if rng(v): parts=[rng(v)+[stp(v)]]
                elif isinstance(v,dict):
                    for kk,vv in v.items():
                        if rng(vv) and kk not in('cooldown','rolls'): parts.append(rng(vv)+[stp(vv)])
                out=[]
                for i,pp in enumerate(parts[:len(slots)]):
                    out.append([pp[0],pp[1],100 if slots[i] else 1,'n',pp[2]])
                return out or None
            vals=per_rarity(d,f)
            tpl=desc
            if t=='omnetic': tpl='This tool counts as every tool type (pickaxe, axe, shovel).'; vals={}
            n_need=len(slots)
            if vals and any(len(x)<n_need for x in vals.values()): vals={}
            if not vals: tpl=re.sub(r'%s%%|%s','?',tpl)
            put(id,d,tpl,vals)
    except Exception as ex:
        put(id,d,cap(t)); print('ERR',id,ex)

# ---- gems
G={}
def gclass(gc):
    if isinstance(gc,str): k=gc.split(':')[-1]; return k,[k]
    if isinstance(gc,dict):
        k=gc.get('key','anything'); t=gc.get('types')
        if isinstance(t,list): return k,[x.split(':')[-1] for x in t]
        return k,'any'
    return 'anything','any'
def attrtpl(a,op):
    p=a.split(':')[-1]; pct= op.lower()!='add_value' or p in PCT
    return f"%s{'%%' if pct else ''} {attrname(a)}", (100 if pct else 1)
for gid,gd in r.get('gems',{}).items():
    ns,p=gid.split(':',1)
    nm=tr(f'item.apotheosis.gem.{gid}',fb=cap(p.split('/')[-1])+' Gem')
    bl=[]
    for bn in gd['bonuses']:
        t=bn['type'].split(':')[-1]
        gcd=bn.get('gem_class') or {'bloody_arrow':{'key':'ranged_weapon','types':['bow','crossbow']},'leech_block':'shield'}.get(t)
        ck,ct=gclass(gcd)
        cl=tr(f'gem_class.{ck}',fb=cap(ck))
        vals=bn.get('values',{}) or {}
        tpl=None; V={}
        try:
            if t=='attribute':
                tpl,sc=attrtpl(bn['attribute'],bn.get('operation','add_value'))
                V={pu:[[v,v,sc,'s',0]] for pu,v in vals.items()}
            elif t=='multi_attribute':
                parts=[];specs=[]
                for m in bn['modifiers']:
                    tt,sc=attrtpl(m['attribute'],m.get('operation','add_value')); parts.append(tt); specs.append((m['values'],sc))
                tpl=', '.join(parts)
                pus=specs[0][0].keys()
                V={pu:[[sv[pu],sv[pu],sc,'s',0] for sv,sc in specs] for pu in pus}
            elif t=='enchantment':
                e=bn.get('enchantment','minecraft:unknown'); e=e if ':' in e else 'minecraft:'+e; en_,ep=e.split(':',1); ename=tr(f'enchantment.{en_}.{ep}',fb=cap(ep))
                mode=bn.get('mode','single')
                tpl= '+%s to all existing enchantments' if mode=='global' else ('+%s '+ename+(' (if present)' if mode=='existing' else ''))
                V={pu:[[v,v,1,'i',0]] for pu,v in vals.items()}
            elif t=='mob_effect':
                tg=bn.get('target','').lower()
                head=tp(f'affix.apotheosis.target.{tg}',fb='Grants %s')
                en=effname(bn['mob_effect']); cd=None
                for v in vals.values():
                    if isinstance(v,dict) and v.get('cooldown'): cd=v['cooldown']
                tpl=head.replace('%s',en+' %s for %ss',1)+(f" [cooldown {cd/20:g}s]" if cd else '')
                V={pu:[[v.get('amplifier',0),v.get('amplifier',0),1,'r',0],[v.get('duration',0),v.get('duration',0),0.05,'n',0]] for pu,v in vals.items()}
            elif t=='damage_reduction':
                tpl=f"{cap(bn['damage_type'])} damage taken is reduced by %s%%"
                V={pu:[[v,v,100,'n',0]] for pu,v in vals.items()}
            elif t=='omnetic':
                tpl='This tool counts as every tool type'
            elif t=='radial':
                tpl='Breaks in a %sx%s area'
                V={pu:[[v['x'],v['x'],1,'i',0],[v['y'],v['y'],1,'i',0]] for pu,v in vals.items()}
            else:
                desc=bn.get('desc') or ('bonus.'+bn['type']+'.desc')
                desc=tp(desc,fb=cap(t))
                if t=='frozen_drops': desc=desc.replace('%s','this weapon',1)
                slots=re.findall(r'%s(%%)?',desc)
                cdv=None
                for pu,v in vals.items():
                    nums=[]
                    if isinstance(v,(int,float)): nums=[v]
                    elif isinstance(v,dict):
                        if t=='bloody_arrow': v={'health_cost':v.get('health_cost'),'damage_mult':v.get('damage_mult'),'cooldown':v.get('cooldown')}
                        for kk,vv in v.items():
                            if kk=='cooldown': cdv=vv
                            elif isinstance(vv,(int,float)): nums.append(vv)
                    V[pu]=[[x,x,100 if (i<len(slots) and slots[i]) else 1,'n',0] for i,x in enumerate(nums[:len(slots)])]
                tpl=desc
                n_need=len(re.findall(r'%s',tpl))
                have=min((len(x) for x in V.values()),default=0)
                if have<n_need:
                    # trailing %s is usually the cooldown
                    kk_=[0]
                    def rep(m,have=have,cdv=cdv):
                        kk_[0]+=1
                        return m.group(0) if kk_[0]<=have else (f"[cooldown {cdv/20:g}s]" if cdv else '')
                    tpl=re.sub(r'%s%%|%s',rep,tpl)
                if not V and '%s' in tpl: tpl=re.sub(r'%s%%|%s','?',tpl)
        except Exception as ex:
            print('GEMERR',gid,t,ex); tpl=cap(t); V={}
        e={'c':cl,'t':ct,'d':tpl}
        if V: e['v']=V
        if bn.get('min_purity'): e['m']=bn['min_purity'].split(':')[-1]
        bl.append(e)
    G[gid]={'n':nm,'b':bl}
# enchantments
E={}; EN={}
for k,v in L.items():
    m=re.match(r'enchantment\.([a-z0-9_.-]+?)\.([a-z0-9_/.]+?)\.desc$',k)
    if m: E[m.group(1)+':'+m.group(2)]=v
    m=re.match(r'enchantment\.([a-z0-9_-]+)\.([a-z0-9_/]+)$',k)
    if m and '%' not in v: EN[m.group(1)+':'+m.group(2)]=v
def lua(o):
    if isinstance(o,dict): return '{'+','.join(f'[{lua(k)}]={lua(v)}' for k,v in o.items())+'}'
    if isinstance(o,list): return '{'+','.join(lua(x) for x in o)+'}'
    if isinstance(o,bool): return 'true' if o else 'false'
    if isinstance(o,(int,float)): return repr(round(o,6))
    import unicodedata
    o=o.replace('\u00b2','2').replace('\u2019',"'")
    o=unicodedata.normalize('NFKD',o).encode('ascii','ignore').decode()
    return json.dumps(o)
s='-- generated by tools/build_tips.py from the mod jars. E=enchant desc, EN=enchant names, A=affixes\nreturn {\nE='+lua(E)+',\nEN='+lua(EN)+',\nA='+lua(res)+',\nG='+lua(G)+'\n}\n'
open(sys.argv[2],'w',encoding='utf-8').write(s)
print(len(E),len(EN),len(res),len(G),len(s))
for k in ['apotheosis:melee/attribute/violent','apotheosis:melee/mob_effect/bloodletting','apotheosis:melee/cleaving','apotheosis:armor/dmg_reduction/blast_forged','apotheosis:breaker/ability/supermassive','irons_apothic:shield/spell/airbending','apotheosis:ranged/enchantment/prosperous','apotheosis:boots/ability/unhurried']:
    print(k,res.get(k))
