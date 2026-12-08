from term import *
def row(name, value=None, mark=None, sel=False): return dict(k='row', name=name, value=value, mark=mark, sel=sel)
def head(text, count=None, tag=None, folded=False, sel=False): return dict(k='head', text=text, count=count, tag=tag, folded=folded, sel=sel)
def text(*segs, indent=2): return dict(k='text', segs=list(segs), indent=indent)
def blank(): return dict(k='text', segs=[])
T = lambda t, r='fg': (t, r)
def dimv(t): return ('text', t, 'dim')

INST = [
 ('agents.ranma', dimv('1d ago'), ('local','dim')), ('blame.ranma', dimv('3w ago'), None),
 ('clock.ranma', dimv('2d ago'), None), ('compose.ranma', dimv('5d ago'), None),
 ('dirjump.ranma', dimv('2mo ago'), None), ('emoji.ranma', dimv('4mo ago'), None),
 ('git.ranma', dimv('6d ago'), None), ('gitbar.ranma', dimv('2w ago'), None),
 ('hako.ranma', dimv('1d ago'), None), ('history.ranma', dimv('3d ago'), None),
 ('hosts.ranma', dimv('5mo ago'), None), ('kizuna.ranma', dimv('2d ago'), None),
 ('kumiko.ranma', ('text','slow 4.1ms','acc'), None), ('lazygit.ranma', dimv('1mo ago'), None),
 ('linkhover.ranma', dimv('3w ago'), None), ('links.ranma', dimv('v0.3.0'), ('pinned','dim')),
 ('marks.ranma', dimv('1w ago'), None), ('media.ranma', dimv('2w ago'), None),
 ('mobile.ranma', dimv('4d ago'), None), ('notes.ranma', dimv('3w ago'), None),
 ('openpath.ranma', dimv('2mo ago'), None), ('pick.ranma', dimv('1mo ago'), None),
 ('pomodoro.ranma', dimv('3mo ago'), None), ('ports.ranma', dimv('5d ago'), None),
 ('quake.ranma', dimv('2mo ago'), None), ('rename.ranma', dimv('6mo ago'), None),
 ('sessions.ranma', dimv('1w ago'), None), ('snippets.ranma', dimv('2mo ago'), None),
 ('tidy.ranma', dimv('3w ago'), None), ('todo.ranma', dimv('1mo ago'), None),
 ('weather.ranma', dimv('4mo ago'), None), ('yank.ranma', dimv('2w ago'), None),
 ('zen.ranma', dimv('– off'), None), ('zoom.ranma', dimv('3w ago'), None),
]
assert len(INST) == 34
def inst_rows(names=None, sel=None, override=None, start=0, n=None):
    out = []
    for nm, v, mk in INST:
        if names and nm not in names: continue
        if override and nm in override:
            o = override[nm]; v = o.get('value', v); mk = o.get('mark', mk)
        out.append(row(nm, v, mk, nm == sel))
    return out[start:(start+n) if n else None]

ED = [('o','options'),('esc','close')]
REST_KEYS = [('u/U','update'),('l','log'),('x','remove')]

def clock_detail(W):
    return [[T('Up to date. Updated 2 days ago: 3 commits,')], [T('l', 'acc'), T(' shows what they brought.')],
            [T('branch ','dim'),T('main'),T(' · at ','dim'),T('4be1c07'),T(' · load ','dim'),T('0.2ms')],
            [T('tags ','dim'),T('bar, time'),T(' · from ','dim'),T('ranma plugins')],
            [T('from ','dim'),T('lua/plugins/clock.lua:1')]]

AVAIL = [('conflicts.ranma',None),('dotenv.ranma',None),('focus.ranma',None),('gh-pr.ranma',None),
         ('jumplist.ranma',None),('keycast.ranma',('unreviewed','dim')),('lsp-status.ranma',None),
         ('netwatch.ranma',None),('pomodoro2.ranma',('unreviewed','dim')),('recent.ranma',None),
         ('scrollmark.ranma',None),('sshmux.ranma',None),('timer.ranma',('unreviewed','dim')),
         ('urlgrab.ranma',None),('worktree.ranma',None)]

SC = []
def scene(key, title, W, H, S, caption):
    SC.append(dict(key=key, title=title, W=W, H=H, S=S, caption=caption))

# ---------- A: at rest, 60 ----------
items = [text(T('Nothing needs you. Checked 12m ago; all load in 31ms.', 'dim'), indent=0), head('Installed', 34)]
items += inst_rows(sel='clock.ranma')
scene('Main', '1 · At rest · 60 cells', 60, 36, dict(count='34 plugins', items=items, scroll=(0, 13),
      detail=clock_detail(60), keys=REST_KEYS, edge=ED),
      ['Nothing needs you, so every group is open and the status corner is empty.',
       'A row says when it last changed. Load time shows only when slow (2ms+);',
       'marks say local, pinned, off. Available (Browse) is folded below Installed.'])
# ---------- A: at rest, 44 ----------
items = [text(T('Nothing needs you · checked 12m ago', 'dim'), indent=0), head('Installed', 34)]
items += inst_rows(sel='clock.ranma', n=8)
scene('A44', '1 · At rest · 44 cells', 44, 23, dict(count='34 plugins', items=items, scroll=(0, 3),
      detail=[[T('Up to date. Updated 2d ago: 3 commits,')], [T('l','acc'), T(' shows what they brought.')],
              [T('branch ','dim'),T('main'),T(' · at ','dim'),T('4be1c07'),T(' · ','dim'),T('0.2ms')],
              [T('tags ','dim'),T('bar, time')],[T('from ','dim'),T('lua/plugins/clock.lua:1')]],
      keys=[('u/U','update'),('l','log'),('x','remove')], edge=ED),
      ['The same at a laptop width: the value column keeps its place,',
       'the detail loses the source list first.'])

# ---------- B: attention ----------
def media_detail():
    return [[T('lua/media/init.lua:42: attempt to index a nil','urg')],[T("value (field 'player')",'urg')],
            [T('e','acc'),T(' opens lua/media/init.lua:42 in a pane.')],
            [T('branch ','dim'),T('main'),T(' · at ','dim'),T('9b2d6f8'),T(' · not loaded','dim')],
            [T('from ','dim'),T('lua/plugins/media.lua:1')]]
itemsB = [head('Failed', 1), row('media.ranma', ('text','✗ load','urg'), sel=True),
          head('Updates', 2), row('history.ranma', ('text','↑ 3','acc')), row('compose.ranma', ('text','↑ 1','acc')),
          head('Installed', 31, tag='1 off · 1 slow · rest fine', folded=True),
          head('Available', 45, tag='from 2 lists', folded=True),
          head('Lists', 2, folded=True), blank(),
          text(T('Installed is folded while something above needs', 'dim')),
          text(T('you. ', 'dim'), T('enter','acc'), T(' on a folded group opens it; ', 'dim'), T('/','acc'), T(' opens all.','dim'))]
scene('B60', '2 · Two updates, one failed load · 60 cells', 60, 36, dict(status=('1 failed','urg'), count='34 plugins',
      items=itemsB, detail=media_detail(), keys=[('e','edit'),('u/U','update'),('l','log')], edge=ED),
      ['Failed and Updates stay open; the 31 fine rows fold into one line that says what is in it.',
       'U updates every row the filter shows: here the two that have updates.'])
itemsB44 = [head('Failed', 1), row('media.ranma', ('text','✗ load','urg'), sel=True),
          head('Updates', 2), row('history.ranma', ('text','↑ 3','acc')), row('compose.ranma', ('text','↑ 1','acc')),
          head('Installed', 31, tag='1 off · rest fine', folded=True),
          head('Available', 45, folded=True), head('Lists', 2, folded=True)]
scene('B44', '2 · Two updates, one failed load · 44 cells', 44, 23, dict(status=('1 failed','urg'), count='34 plugins',
      items=itemsB44, detail=[[T('lua/media/init.lua:42: attempt to','urg')],[T("index a nil value (field 'player')",'urg')],
            [T('e','acc'),T(' opens it at line 42 in a pane.')],
            [T('main','fg'),T(' · at ','dim'),T('9b2d6f8'),T(' · not loaded','dim')],
            [T('from ','dim'),T('lua/plugins/media.lua:1')]],
      keys=[('e','edit'),('u/U','update')], edge=ED),
      ['Everything that needs you fits in ten rows with nothing scrolled,',
       'because the 31 fine plugins are one folded line.'])

# ---------- C: run + install + scroll ----------
itemsC = [head('Installed', 31, tag='1 off · rest fine', folded=True),
          head('Available', 45, tag='from 2 lists'),
          row('blame-line.ranma', None), row('conflicts.ranma', None),
          row('dotenv.ranma', ('text','queued','dim'), ('new','acc')),
          row('focus.ranma', ('meter','clone',0.5), ('new','acc'), sel=True),
          row('gh-pr.ranma', None), row('jumplist.ranma', None), row('keycast.ranma', None, ('unreviewed','dim')),
          row('lsp-status.ranma', None), row('netwatch.ranma', None), row('pane-title.ranma', None),
          row('recent.ranma', None), row('scrollmark.ranma', None), row('sshmux.ranma', None),
          row('timer.ranma', None, ('unreviewed','dim')), row('urlgrab.ranma', None), row('worktree.ranma', None),
          row('yazi-open.ranma', None), row('zellij-keys.ranma', None, ('unreviewed','dim')),
          row('… 25 more', None), head('Needs a newer ranma', 1), row('float.ranma', ('text','needs 0.2.0','dim'))]
scene('C60', '3 · An update of 3 running; the user installs from Available · 60 cells', 60, 36, dict(
      status=('5 tasks','acc'), count='34 plugins · 45 to browse', items=itemsC, scroll=(3, 12),
      detail=[[T("Cloning into '.part-focus.ranma.k3'...",'dim')],[T('remote: Enumerating objects: 88, done.','dim')],
              [T('Receiving objects:  52% (46/88)')],[T('Dims every pane but the focused one.')],
              [T('from ','dim'),T('ranma plugins'),T(' · ','dim'),T('masshirodev/focus.ranma')],
              [T('writes ','dim'),T('lua/plugins/focus.lua')]],
      rule=[T('4 running','acc'),T(' · ','dim'),T('1 queued','fg')], rule_right=[T('c/C','key'),T(' cancel','dim')],
      keys=[('c','cancel'),('w','web'),('enter','open')], edge=ED),
      ['Updates of history, compose and marks run above, out of view. i on focus starts beside them;',
       'i on dotenv waits as queued: four run at once (hako.concurrency). Nothing blocks a key.',
       'The rule above the keys is the run, wherever the list is scrolled; rows never move while it goes.'])

# ---------- D: cancelling, one failed ----------
itemsD = [head('Updates', 3), row('history.ranma', ('text','✓ +3','fg')), row('compose.ranma', ('text','cancelling','dim')),
          row('marks.ranma', ('text','✗ build','urg'), sel=True),
          head('Installed', 31, tag='1 off · rest fine', folded=True),
          head('Available', 45, tag='from 2 lists'),
          row('blame-line.ranma', None), row('conflicts.ranma', None),
          row('dotenv.ranma', ('text','– cancelled','dim'), ('new','acc')),
          row('focus.ranma', ('text','cancelling','dim'), ('new','acc')),
          row('gh-pr.ranma', None), row('jumplist.ranma', None), row('keycast.ranma', None, ('unreviewed','dim')),
          row('lsp-status.ranma', None), row('netwatch.ranma', None), row('pane-title.ranma', None),
          row('recent.ranma', None), row('scrollmark.ranma', None), row('sshmux.ranma', None),
          row('timer.ranma', None, ('unreviewed','dim')), row('urlgrab.ranma', None), row('worktree.ranma', None),
          row('yazi-open.ranma', None)]
scene('D60', '4 · C cancels the run; marks failed mid-run · 60 cells', 60, 36, dict(
      status=('1 failed','urg'), count='34 plugins · 45 to browse', items=itemsD, scroll=(0, 9),
      detail=[[T('cc -O2 -o bin/marks src/index.c','dim')],[T('src/index.c:12: error: unknown type name','dim')],
              [T("make: *** [Makefile:4: bin/marks] Error 1",'fg')],
              [T('u','acc'),T(' builds it again. The checkout moved; the lock did not.')],
              [T('build ','dim'),T('make'),T(' · exit ','dim'),T('2'),T(' · at ','dim'),T('58be7d1')],
              [T('from ','dim'),T('lua/plugins/marks.lua:1')]],
      rule=[T('cancelling 2','acc'),T(' · ','dim'),T('1 dropped','dim'),T(' · ','dim'),T('1 failed','urg')],
      keys=[('u','build'),('l','log'),('x','remove')], edge=ED),
      ['C stops the whole run without asking: nothing is deleted. A queued task is dropped at once;',
       'a running one stops and its half-made clone is thrown away. history had landed and keeps it.',
       'marks failed before the cancel and says so where it stands; it moves to Failed on the next open.'])

# ---------- E: reload ----------
itemsE = [head('Updates', 3), row('history.ranma', ('text','✓ +3','fg')), row('compose.ranma', ('text','✓ +1','fg')),
          row('marks.ranma', ('text','✓ +12','fg')),
          head('Installed', 31, tag='1 off · rest fine', folded=True),
          head('Available', 45, tag='from 2 lists'),
          row('blame-line.ranma', None), row('conflicts.ranma', None),
          row('dotenv.ranma', ('text','✓ installed','fg'), ('new','acc')),
          row('focus.ranma', ('text','✓ installed','fg'), ('new','acc'), sel=True),
          row('gh-pr.ranma', None), row('jumplist.ranma', None), row('keycast.ranma', None, ('unreviewed','dim')),
          row('lsp-status.ranma', None), row('netwatch.ranma', None), row('pane-title.ranma', None),
          row('recent.ranma', None), row('scrollmark.ranma', None), row('sshmux.ranma', None),
          row('timer.ranma', None, ('unreviewed','dim')), row('urlgrab.ranma', None), row('worktree.ranma', None),
          row('yazi-open.ranma', None)]
focusdet = [[T('Installed. Dims every pane but the focused one.')],[T('o','acc'),T(' sets how dim; it loads from the next reload on.')],
            [T('branch ','dim'),T('main'),T(' · at ','dim'),T('e02a71c'),T(' · load ','dim'),T('0.3ms')],
            [T('tags ','dim'),T('panes, ui'),T(' · from ','dim'),T('ranma plugins')],
            [T('from ','dim'),T('lua/plugins/focus.lua:1')]]
scene('E60a', '5a · The run ends and ranma reloads under the screen · 60 cells', 60, 36, dict(
      status=('reloading','dim'), count='34 plugins · 45 to browse', items=itemsE, scroll=(0, 9),
      detail=focusdet, rule=[T('5 done','fg'),T(' · ','dim'),T('reloading ranma','dim')],
      footer_text=[T('Keys wait a moment for the reload.','dim')], edge=ED),
      ['The screen does not close. ranma keeps the frame, the rows, the selection, the scroll',
       'and the filter while Lua starts over; for that moment keys wait and the corner says so.',
       'One reload for the whole run: hako holds ranma\'s own reloads until its queue is empty.'])
scene('E60b', '5b · A moment later: nothing moved · 60 cells', 60, 36, dict(
      status=('✓ 5 done','fg'), count='36 plugins · 43 to browse', items=itemsE, scroll=(0, 9),
      detail=focusdet, rule=[T('5 done in 0:41','fg'),T(' · ','dim'),T('reloaded','dim')],
      keys=[('u/U','update'),('l','log'),('x','remove')], edge=ED),
      ['The new hako takes the same screen over. Finished rows keep their outcome in place;',
       'groups are worked out again only when the screen is next opened or the filter changes.',
       'The rule goes back to a plain line at the next key.'])

# ---------- F: filters ----------
scene('F60a', '6a · A filter by state: /updates · 60 cells', 60, 36, dict(
      query='updates', count='2 of 34', items=[head('Updates', 2), row('history.ranma', ('text','↑ 3','acc'), sel=True),
      row('compose.ranma', ('text','↑ 1','acc')), blank(),
      text(T('U','acc'), T(' updates both: capitals act on every row shown.','dim')), blank(),
      text(T('States: ','dim'),T('failed updates missing off slow local','fg')),
      text(T('        ','dim'),T('pinned stray working','fg')),
      text(T('Also: name words, ','dim'),T('#tag','fg'),T(', ','dim'),T('from:list','fg'),T('. Words add up:','dim')),
      text(T('/updates #git','fg'),T(' is what has updates and is tagged git.','dim'))],
      detail=[[T('7d02e4b ','dim'),T('keep the query when the pane scrolls')],[T('c11a9e0 ','dim'),T('match across wrapped lines')],
              [T('58be7d1 ','dim'),T('doc: the on_query delay')],[],
              [T('branch ','dim'),T('main'),T(' · at ','dim'),T('a3f91c2'),T(' · behind ','dim'),T('3')],
              [T('from ','dim'),T('lua/plugins/history.lua:1')]],
      keys=[('u/U','update'),('l','log'),('x','remove')], edge=[('o','options'),('esc','clear')]),
      ['/ takes state words as well as names. The filter opens every folded group,',
       'and esc clears it before it closes the screen.'])
scene('F60b', '6b · A filter that matches nothing · 60 cells', 60, 36, dict(
      query='faild', count='0 of 79', D=0, items=[text(T('Nothing matches faild.')), blank(),
      text(T('Words match names, descriptions and authors.','dim')),
      text(T('States: ','dim'),T('failed updates missing off slow local','fg')),
      text(T('        pinned stray working','fg')),
      text(T('Tags: ','dim'),T('#git #ai #ui #panes #bar #files #search','fg')),
      text(T('      #sessions #time #navigation','fg')),
      text(T('Lists: ','dim'),T("from:official from:yuzu",'fg')), blank(),
      text(T('ctrl+u','acc'),T(' clears the line; ','dim'),T('esc','acc'),T(' clears the filter.','dim'))],
      keys=[('a','add'),('f','check')], edge=[('o','options'),('esc','clear')]),
      ['Installed and Available are searched together (79), so the empty state names',
       'every word the line understands, as Browse did.'])

# ---------- G: delete ask ----------
itemsG = inst_rows(sel='pomodoro.ranma', override={'pomodoro.ranma': {'mark': ('deletes','urg')}}, start=13, n=21)
itemsG = [head('Installed', 34)] + itemsG
scene('G60', '7 · x asks before it deletes · 60 cells', 60, 36, dict(
      status=('remove?','urg'), count='34 plugins', items=itemsG, scroll=(10, 13), ask=True,
      detail=[[T('Remove pomodoro.ranma?','urg')],[T('Deletes its spec file and its clone:')],
              [T('lua/plugins/pomodoro.lua','b'),T('        1 spec','dim')],[T('hako/pomodoro.ranma','b'),T('             84K','dim')],
              [T('ranma reloads after; this screen stays open.','dim')]],
      keys=[('y','remove','urg'),('esc','keep it')], edge=ED),
      ['Unchanged rule: x asks, only y answers, any other key keeps it. The row is marked deletes.',
       'A run going underneath goes on; the ask only takes the keys.'])

# ---------- H: Browse ----------
itemsH = [head('Installed', 34, folded=True), head('Available', 45, tag='from 2 lists')]
itemsH += [row(n, None, m, n == 'focus.ranma') for n, m in AVAIL]
itemsH += [row('… 30 more', None), head('Needs a newer ranma', 1), row('float.ranma', ('text','needs 0.2.0','dim')),
           head('Lists', 2), row('ranma plugins', ('text','38 plugins','dim'), ('official','dim'))]
scene('H60a', '8a · Browse is a group of the same list · 60 cells', 60, 36, dict(
      count='34 plugins · 45 to browse', items=itemsH, scroll=(0, 10),
      detail=[[T('Dims every pane but the focused one, so you')],[T('always know where the keys go.')],
              [T('from ','dim'),T('ranma plugins')],[T('needs ','dim'),T('ranma 0.1.0 or newer')],
              [T('masshirodev/focus.ranma')],[T('tags ','dim'),T('panes, ui')]],
      keys=[('i/I','install'),('w','web')], edge=ED),
      ['No second view: Available, Needs a newer ranma and Lists are the last groups, folded',
       'until tab reaches them or a filter opens them. Installing changes nothing about where you are.'])
itemsH2 = [head('Installed', 4), row('blame.ranma', dimv('3w ago')), row('git.ranma', dimv('6d ago')),
           row('gitbar.ranma', dimv('2w ago')), row('lazygit.ranma', dimv('1mo ago')),
           head('Available', 3), row('conflicts.ranma', None, sel=True), row('gh-pr.ranma', None),
           row('worktree.ranma', None)]
scene('H60b', '8b · One filter over both: /#git · 60 cells', 60, 36, dict(
      query='#git', count='7 of 79', items=itemsH2,
      detail=[[T('Lists the files with conflict markers in the')],[T("focused pane's repository; enter opens one.")],
              [T('from ','dim'),T('ranma plugins')],[T('needs ','dim'),T('git'),T(' · ranma 0.1.0 or newer','dim')],
              [T('masshirodev/conflicts.ranma')],[T('tags ','dim'),T('git')]],
      keys=[('i/I','install'),('w','web')], edge=[('o','options'),('esc','clear')]),
      ['What you have and what you could have, for one tag, in one list.',
       'I here installs the three not installed yet; it never touches the four that are.'])

# ---------- I: keys card ----------
card = dict(w=56, y=2, lines=[
  ('u U', 'update it · every row shown'), ('i I', 'install it · every row shown'),
  ('x X', 'remove it · every stray shown', 'asks'), ('r R', 'back to the lock · every row'),
  ('c C', 'cancel its task · the whole run'), ('S', 'sync: install and update all'),
  ('f', 'check for updates'), ('a', 'add owner/repo or a URL'),
  ('l', 'what updates brought'), ('e', 'open the error at its line'),
  ('w', 'its page in the browser'), ('o', 'its options in settings'),
  ('t', 'turn a list off · on', 'list'),
  ('--', 'on a group heading'), ('u i x c', 'act on that group'), ('enter', 'fold or open it'),
  ('--', 'ranma'), ('↑↓ j k', 'move'), ('tab', 'next group'),
  ('/', 'filter: words, states, #tag'), ('space', 'peek at the panes'), ('esc', 'clear the filter · close')])
items = [text(T('Nothing needs you. Checked 12m ago; all load in 31ms.', 'dim'), indent=0), head('Installed', 34)] + inst_rows(sel='clock.ranma')
scene('I60', '9 · ? : the whole key map · 60 cells', 60, 36, dict(count='34 plugins', items=items, scroll=(0, 13),
      detail=clock_detail(60), keys=REST_KEYS, edge=ED, card=card),
      ['Five pairs, lower case for this row (or this group), capital for every row shown.',
       'No selection mode and no separate Browse view: space peeks again, B is gone.'])
