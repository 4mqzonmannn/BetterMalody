#!/usr/bin/env python3
# iOS 実機で dlopen できるか(必須シンボルが iOS SDK に全部あるか)を Mac 上で確かめる。
# 使い方: ios_symcheck.py <iOS 化した Mach-O> [SDK 名(既定 iPhoneOS18.0.sdk)] [キャッシュ dir]
# 公開 SDK コピー(github.com/xybp888/iOS-SDKs)の .tbd を取得して、strong import を各ライブラリ(+再エクスポート)の export と突き合わせる。
# 終了コード: 0 = 不足なし(取得できなかった .tbd は警告) / 1 = 不足あり、または同じ dylib の二重リンク(iOS の dyld が拒否する)
import sys, os, re, subprocess, urllib.request, json
SDKN=sys.argv[2] if len(sys.argv)>2 else "iPhoneOS18.0.sdk"
BASE="https://raw.githubusercontent.com/xybp888/iOS-SDKs/master/%s" % SDKN
bin_=sys.argv[1]; cache=sys.argv[3] if len(sys.argv)>3 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "build", "tbdcache", SDKN); os.makedirs(cache, exist_ok=True)
def tbd_path(inst):
    p = inst
    if p.endswith('.dylib'): p = p[:-6]
    return p + '.tbd'
def fetch(inst):
    loc = os.path.join(cache, tbd_path(inst).strip('/').replace('/','_'))
    if not os.path.exists(loc):
        try:
            d = urllib.request.urlopen(BASE + tbd_path(inst)).read().decode()
        except Exception as e:
            return ''          # 取得失敗はキャッシュしない
        open(loc,'w').write(d)
    return open(loc).read()
def parse_docs(text):
    # split into docs; return dict install-name -> (symbols set, reexports list)
    docs = {}
    for doc in re.split(r'\n(?=--- !tapi-tbd)', text):
        m = re.search(r"install-name:\s*'?([^'\n]+)'?", doc)
        if not m: continue
        inst = m.group(1).strip()
        syms=set(); reex=[]
        # crude: gather list contents under keys
        for key, body in re.findall(r"(symbols|weak-symbols|thread-local-symbols|objc-classes|objc-eh-types|objc-ivars|libraries):\s*\[(.*?)\]", doc, re.S):
            items=[x.strip().strip("'") for x in body.replace('\n',' ').split(',') if x.strip()]
            if key=='libraries': reex += items; continue
            for it in items:
                if key=='objc-classes': syms |= {'_OBJC_CLASS_$_'+it, '_OBJC_METACLASS_$_'+it}
                elif key=='objc-eh-types': syms.add('_OBJC_EHTYPE_$_'+it)
                elif key=='objc-ivars': syms.add('_OBJC_IVAR_$_'+it)
                else: syms.add(it)
        docs[inst]=(syms, reex)
    return docs
alldocs={}; missing_tbd=set()
def load(inst):
    if inst in alldocs: return
    t = fetch(inst)
    if not t: missing_tbd.add(inst); alldocs[inst]=(set(),[]); return
    for k,v in parse_docs(t).items(): alldocs.setdefault(k,v)
    if inst not in alldocs: alldocs[inst]=(set(),[])
def exports(inst, seen=None):
    seen = seen or set()
    if inst in seen: return set()
    seen.add(inst); load(inst)
    s,re_ = alldocs[inst]; out=set(s)
    for r in re_: out |= exports(r, seen)
    return out
libs = [l.split(' (')[0].strip() for l in subprocess.run(['otool','-L',bin_],capture_output=True,text=True).stdout.splitlines()[2:]]
# iOS の dyld は同じ dylib の LC_LOAD_DYLIB が二重だと "duplicate linked dylib" で拒否する(macOS では通る)
dups = sorted({l for l in libs if libs.count(l) > 1})
# 先に取れる .tbd を全部読む(UIKitCore など、他の .tbd の中に入っているライブラリを引けるように)
for l in libs:
    t = fetch(l)
    if t:
        for k,v in parse_docs(t).items(): alldocs.setdefault(k,v)
short = {}
for l in libs:
    b=os.path.basename(l); b=b[:-6] if b.endswith('.dylib') else b
    pass
    short.setdefault(b, []).append(l)
nm = subprocess.run(['nm','-m','-u',bin_],capture_output=True,text=True).stdout
bad=[]; cnt=0
ex_cache={}
for line in nm.splitlines():
    m = re.match(r'\s*\(undefined\) (weak )?external (\S+) \(from (\S+)\)', line)
    if not m: continue
    weak, sym, frm = m.groups()
    if weak: continue
    cnt+=1
    frm = {'libSystem':'libSystem.B','libobjc':'libobjc.A'}.get(frm, frm)
    cands = short.get(frm) or short.get(re.sub(r'\.\d.*$','',frm)) or []
    if not cands: bad.append((frm, sym, 'lib?')); continue
    for c in cands: load(c)
    if all(c in missing_tbd for c in cands): continue   # .tbd を取れなかったライブラリは確かめない(警告だけ)
    ok=False
    for c in cands:
        if c not in ex_cache: ex_cache[c]=exports(c)
        if sym in ex_cache[c]: ok=True
    if not ok: bad.append((frm,sym,''))
print("ios_symcheck (%s): strong imports %d, missing %d, duplicate dylibs %d" % (SDKN, cnt, len(bad), len(dups)))
for d in dups: print("  DUPLICATE linked dylib", d)
if missing_tbd: print("  WARNING: could not fetch .tbd (not checked):", ", ".join(sorted(missing_tbd)))
for b in bad[:60]: print("  MISSING", *b)
sys.exit(1 if bad or dups else 0)
