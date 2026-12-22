# Do two builds contain the same code? Compares __TEXT section hashes (signatures/UUIDs ignored).
import sys,runpy,subprocess,tempfile,glob,os
src=open(os.path.join(os.path.dirname(__file__),'audit.py')).read()
ns={}; exec(src[src.index('import sys'):src.index('new=sys.argv')],ns)
a,b=[ns['macho'](glob.glob(ns['unpack'](x)+'/**/*.dylib',recursive=True)[0]) for x in sys.argv[1:3]]
diff=[(k,s) for k in a for s in set(a[k]['sect'])|set(b[k]['sect']) if a[k]['sect'].get(s)!=b[k]['sect'].get(s)]
print('PASS binary matches a rebuild of this commit' if not diff else f'FAIL sections differ: {diff}'); sys.exit(bool(diff))
