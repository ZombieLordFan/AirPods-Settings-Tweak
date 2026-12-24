import plistlib,re
def ok(name,cond):
    print(('PASS ' if cond else 'FAIL ')+name); ok.bad |= not cond
ok.bad=False
P='layout/Library/PreferenceLoader/Preferences/AirPodsSettings'
items={i['key']:i['default'] for i in plistlib.load(open(P+'.plist','rb'))['items'] if 'key' in i}
for key,val in [('enabled',True),('noiseControl',False),('diagnostics',False),('applePage',False),('modernPage',False)]:
    ok(f'static: {key} defaults to {val}', items.get(key) is val)
ids={int(x,16) for x in re.findall(r'case (0x20[0-9A-F]{2})',open('APSDetailController.m').read())}
ok('static: product ID list is the expected 12', ids=={0x2002,0x200F,0x2013,0x2019,0x201B,0x200E,0x2014,0x2024,0x2027,0x2028,0x200A,0x201F})
ok('static: injects into Settings only', re.findall(r'"(com\.[^"]+)"',open('AirPodsSettings.plist').read())==['com.apple.Preferences'])
raise SystemExit(ok.bad)
