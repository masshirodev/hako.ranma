import json, os, datetime
from term import panel, to_html
import scenes
OUT = '/home/claude/canvas/project'
HEAD = '''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>{title}</title>
<script src="./support.js"></script>
</head>
<body>
<x-dc>
<helmet>
<link rel="preconnect" href="https://fonts.googleapis.com">
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Inter:wght@400;600;700&amp;family=JetBrains+Mono:wght@400;700&amp;display=swap">
<style>
body{{margin:0}}
a{{color:#89b4fa}}a:hover{{color:#b4befe}}
.term{{font-family:'JetBrains Mono',monospace;font-size:14px;font-variant-ligatures:none}}
.term .r{{height:18px;line-height:18px;white-space:pre;display:flex}}
.term .r>span{{display:block;height:18px;line-height:18px;flex:none}}
.term .w{{display:inline-block;width:1ch;text-align:center;overflow:hidden;vertical-align:top;height:18px}}
</style>
</helmet>
'''
TAIL = '''</x-dc>
<script type="text/x-dc" data-dc-script data-props='{{"$preview":{{"width":{w},"height":{h}}}}}'>
class Component extends DCLogic {{
renderVals() {{
return {{}};
}}
}}
</script>
</body>
</html>
'''
boards = {}
for s in scenes.SC:
    g = panel(s['W'], s['H'], s['S'])
    W = 600 if s['W'] == 60 else 440
    import math
    tot = len(' '.join(s['caption'])); cpl = 78 if s['W']==60 else 54
    H = 32 + s['H']*18 + 24 + (math.ceil(tot/cpl)+1)*20 + 32
    cap = '<p style="margin: 0">' + ' '.join(s['caption']) + '</p>'
    body = f'''<div style="width: {W}px; height: {H}px; box-sizing: border-box; padding: 32px; background: #1e1e2e; display: flex; flex-direction: column; align-items: center; gap: 24px">
<div class="term" style="width: {s['W']}ch; flex-shrink: 0" role="img" aria-label="{s['title']}">
{to_html(g)}
</div>
<div style="width: 100%; display: flex; flex-direction: column; gap: 6px; font-family: Inter, sans-serif; font-size: 13px; line-height: 1.5; color: #bac2de">
{cap}
</div>
</div>
'''
    fn = s['key'] + '.dc.html'
    open(os.path.join(OUT, fn), 'w').write(HEAD.format(title=s['title']) + body + TAIL.format(w=W, h=H))
    boards[fn] = dict(w=W, h=H, title=s['title'])
ans = open('answers.html').read()
AH = 1800
ans = ans.replace('<div style="width: 1100px; box-sizing', f'<div style="width: 1100px; min-height: {AH}px; box-sizing', 1)
open(os.path.join(OUT, 'Answers.dc.html'), 'w').write(HEAD.format(title='Answers to the brief') + ans + TAIL.format(w=1100, h=AH))
boards['Answers.dc.html'] = dict(w=1100, h=AH, title='Answers, the key map, and what ranma needs')
rows = [['Main','A44','B60','B44'], ['C60','D60','E60a','E60b'], ['F60a','F60b','G60','I60'], ['H60a','H60b','Answers']]
titles = ['At rest, and when something needs you', 'Working while work runs: a run, a cancel, a reload', 'Narrowing, deleting, and the keys', 'Browse as a group, and the answers']
B = {}; order = []; notes = {}
y = 0
for ri, r in enumerate(rows):
    x = 0; hmax = 0
    for k in r:
        fn = k + '.dc.html'; b = boards[fn]
        B[fn] = dict(x=x, y=y, w=b['w'], h=b['h'], title=b['title'])
        order.append(fn); x += b['w'] + 80; hmax = max(hmax, b['h'])
    notes[f'row{ri}'] = dict(x=0, y=y-240, text=titles[ri], kind='title1', maxW=x-80)
    y += hmax + 120 + 240
# Main entry: first artboard named Main? keep A60 as first via launch
canvas = {"v":3, "createdOnFiles":{"v":1,"at":datetime.datetime.now(datetime.UTC).strftime('%Y-%m-%dT%H:%M:%SZ')},
          "title":"hako: a screen that keeps up [finished]", "launch":{"view":"canvas"}, "pages":[], "boards":B, "order":order,
          "notes":notes, "designSystems":[]}
json.dump(canvas, open(os.path.join(OUT, 'canvas.json'), 'w'), ensure_ascii=False, indent=1)
print(order)
