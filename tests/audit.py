#!/usr/bin/env python3
"""Static audit of a .deb. Never executes package contents. Usage: audit.py NEW.deb [OLD.deb]"""
import sys,os,subprocess as sp,tempfile,glob,struct,plistlib,hashlib,re
bad=[]
def ok(n,c): print(('PASS ' if c else 'FAIL ')+n); c or bad.append(n)
def unpack(deb):
    d=tempfile.mkdtemp(); sp.run(['dpkg-deb','-R',deb,d],check=True); return d
def files(d):
    return {os.path.relpath(os.path.join(r,f),d):os.path.join(r,f) for r,ds,fs in os.walk(d) for f in fs+[x for x in ds if os.path.islink(os.path.join(r,x))]}
def field(deb,k): return sp.run(['dpkg-deb','-f',deb,k],capture_output=True,text=True).stdout.strip()
def macho(path):
    b=open(path,'rb').read(); out={}
    assert b[:4]==b'\xca\xfe\xba\xbe'
    for i in range(struct.unpack('>I',b[4:8])[0]):
        _,sub,off,size,_=struct.unpack('>5I',b[8+i*20:28+i*20]); s=b[off:off+size]; p=32
        a={'libs':[],'sect':{},'undef':[],'signed':False}
        for _ in range(struct.unpack('<I',s[16:20])[0]):
            c,l=struct.unpack('<II',s[p:p+8])
            if c in (0xc,0x80000018,0x8000001f): a['libs'].append(s[p+struct.unpack('<I',s[p+8:p+12])[0]:p+l].split(b'\0')[0].decode())
            if c==0x1d: a['signed']=True
            if c==2:
                so,n,st,_=struct.unpack('<4I',s[p+8:p+24])
                for k in range(n):
                    x,t=struct.unpack('<IB',s[so+k*16:so+k*16+5])
                    if t&0xe==0 and x: a['undef'].append(s[st+x:s.index(b'\0',st+x)].decode())
            if c==0x19:
                for k in range(struct.unpack('<I',s[p+64:p+68])[0]):
                    q=p+72+k*80; name=s[q:q+16].rstrip(b'\0').decode(); seg=s[q+16:q+32].rstrip(b'\0').decode()
                    sz=struct.unpack('<Q',s[q+40:q+48])[0]; fo=struct.unpack('<I',s[q+48:q+52])[0]
                    if seg=='__TEXT': a['sect'][name]=hashlib.sha256(s[fo:fo+sz]).hexdigest()[:12]
            p+=l
        out['arm64e' if sub&0xff==2 else 'arm64']=a
    return out
new=sys.argv[1]; d=unpack(new); f=files(d)
P='var/jb/Library/'
allowed=re.compile('DEBIAN/control$|'+P+r'(MobileSubstrate/DynamicLibraries/AirPodsSettings\.(dylib|plist)|PreferenceLoader/Preferences/AirPodsSettings\w*\.plist)$')
for n in sorted(f): print('  file',n,oct(os.lstat(f[n]).st_mode&0o7777))
ok('only expected files, no maintainer scripts',all(allowed.match(n) for n in f))
ok('no symlinks, setuid or world-writable files',not any(os.path.islink(p) or os.lstat(p).st_mode&0o6002 for p in f.values()))
ok('architecture iphoneos-arm64',field(new,'Architecture')=='iphoneos-arm64')
dep=field(new,'Depends'); print('  Depends:',dep)
ok('dependencies are the expected set',{x.split()[0] for x in dep.split(', ')}=={'mobilesubstrate','preferenceloader','firmware'})
flt=plistlib.load(open(f[P+'MobileSubstrate/DynamicLibraries/AirPodsSettings.plist'],'rb'))
ok('filter is exactly Settings',flt=={'Filter':{'Bundles':['com.apple.Preferences']}})
m=macho(f[P+'MobileSubstrate/DynamicLibraries/AirPodsSettings.dylib'])
ok('arm64 and arm64e slices',set(m)=={'arm64','arm64e'})
risky=re.compile(r'^_(socket|connect|system|popen|fork|posix_spawn|exec\w+|reboot|kill|unlink|remove|CFNetwork.*|OBJC_CLASS_\$_NSURL(Session|Connection)|OBJC_CLASS_\$_NSTask)$')
for arch,a in m.items():
    for l in a['libs']: print('  ',arch,'links',l)
    ok(arch+': signed',a['signed'])
    ok(arch+': no network, process or file-deletion imports',a['undef'] and not [u for u in a['undef'] if risky.match(u)])
    ok(arch+': no private framework hard-linked',not any('PrivateFrameworks' in l and 'Preferences.framework' not in l for l in a['libs']))
if len(sys.argv)>2:
    o=files(unpack(sys.argv[2]))
    print(f'Compared with version {field(sys.argv[2],"Version")}: added {sorted(set(f)-set(o))} removed {sorted(set(o)-set(f))}')
    print('  changed',sorted(n for n in set(f)&set(o) if open(f[n],'rb').read()!=open(o[n],'rb').read()))
    om=macho(o[P+'MobileSubstrate/DynamicLibraries/AirPodsSettings.dylib'])
    for arch in m: print('  ',arch,'new imports',sorted(set(m[arch]['undef'])-set(om[arch]['undef'])))
# install and purge into an empty directory: tests dpkg file handling only, not iOS
r=tempfile.mkdtemp(); os.makedirs(r+'/var/lib/dpkg/info'); os.makedirs(r+'/var/lib/dpkg/updates'); open(r+'/var/lib/dpkg/status','w').close()
base=['dpkg',f'--root={r}',f'--log={r}/log','--force-not-root','--force-architecture','--force-depends']
i=sp.run(base+['-i',new],capture_output=True,text=True)
ok('dpkg install into empty root',i.returncode==0 and all(os.path.exists(os.path.join(r,n)) for n in f if not n.startswith('DEBIAN')))
u=sp.run(base+['-P',field(new,'Package')],capture_output=True,text=True)
ok('purge removes every installed file',u.returncode==0 and not os.path.exists(r+'/var/jb'))
print(len(bad),'failure(s). Passing is not proof that the package is safe on a device.'); sys.exit(bool(bad))
