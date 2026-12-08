import html
C = dict(bg='#1e1e2e', panel='#313244', fg='#cdd6f4', dim='#6c7086', acc='#89b4fa', urg='#f38ba8',
         frame='#f38ba8', rule='#45475a', sfg='#1e1e2e', sbg='#89b4fa', sdim='#4c5f86', card='#6c7086')
def L(s): return len(s)
class G:
    def __init__(s, W, H):
        s.W, s.H = W, H
        s.c = [[[' ', 'fg', 'panel', False] for _ in range(W)] for _ in range(H)]
    def set(s, x, y, ch, fg=None, bg=None, b=None):
        if 0 <= x < s.W and 0 <= y < s.H:
            c = s.c[y][x]; c[0] = ch
            if fg: c[1] = fg
            if bg: c[2] = bg
            if b is not None: c[3] = b
    def put(s, x, y, t, fg='fg', bg=None, b=False):
        for ch in t:
            s.set(x, y, ch, fg, bg, b); x += 1
        return x
    def fill(s, x, y, w, h, bg):
        for yy in range(y, y+h):
            for xx in range(x, x+w):
                s.set(xx, yy, ' ', 'fg', bg, False)

def trunc(t, w):
    if w <= 0: return ''
    return t if L(t) <= w else t[:max(0, w-1)] + '…'

def role_st(role, sel):
    role = role or 'fg'
    if sel:
        if role == 'dim': return ('sdim', False)
        return ('sfg', role in ('acc', 'urg', 'b'))
    if role == 'b': return ('fg', True)
    return (role, role == 'urg')

def segw(segs): return sum(L(t) for t, r in segs)

def value_segs(v, CW, sel):
    if v is None: return []
    k = v[0]
    if k == 'text': return [(v[1], v[2])]
    if k == 'meter':
        word, frac = v[1], v[2]
        mw = 13 if CW >= 60 else 7 if CW >= 40 else 5 if CW >= 34 else 0
        out = [(word, 'acc')]
        if mw:
            out.append((' ', 'fg'))
            kk = round(frac * (mw-1))
            for i in range(mw):
                out.append(('━', 'acc') if i < kk else ('●', 'b') if i == kk else ('─', 'dim'))
        return out
    if k == 'time': return [(v[1], 'acc'), (' ' + v[2], 'fg')]
    return []

def draw_segs(g, x, y, segs, sel=False, maxx=None):
    for t, r in segs:
        fg, b = role_st(r, sel)
        if r == 'acc' and not sel: fg = 'acc'
        for ch in t:
            if maxx is not None and x >= maxx: return x
            g.set(x, y, ch, fg, None, b); x += 1
    return x

def draw_row(g, x0, y, CW, it):
    name = it['name']; sel = it.get('sel'); v = it.get('value'); mark = it.get('mark')
    if sel: g.fill(x0-1, y, CW+2, 1, 'sbg')
    g.set(x0, y, '›' if sel else ' ', 'sfg' if sel else 'acc', None, True)
    segs = value_segs(v, CW, sel)
    vx = x0 + CW - segw(segs)
    mk = mark[0] if mark else ''
    mkw = L(mk) + 1 if mk else 0
    room = vx - (x0+2) - 2 - mkw
    nm = trunc(name, room)
    g.put(x0+2, y, nm, 'sfg' if sel else 'fg', None, False)
    if mk:
        fg, b = role_st(mark[1], sel)
        g.put(x0+2+L(nm)+1, y, mk, fg, None, b or mark[1] != 'dim')
    x = vx
    for t, r in segs:
        if r == 'b': fg, b = ('sfg', True) if sel else ('fg', True)
        elif r == 'acc': fg, b = ('sfg', True) if sel else ('acc', False)
        elif r == 'dim': fg, b = ('sdim', False) if sel else ('dim', False)
        elif r == 'urg': fg, b = ('sfg', True) if sel else ('urg', True)
        else: fg, b = ('sfg', False) if sel else ('fg', False)
        x = g.put(x, y, t, fg, None, b)

def draw_head(g, x0, y, CW, it):
    sel = it.get('sel'); folded = it.get('folded')
    if sel: g.fill(x0-1, y, CW+2, 1, 'sbg')
    x = x0
    if folded:
        x = g.put(x, y, '▸ ', 'sfg' if sel else 'acc', None, True)
    x = g.put(x, y, it['text'], 'sfg' if sel else 'acc', None, True)
    if it.get('tag'):
        x = g.put(x+1, y, it['tag'], 'sdim' if sel else 'dim')
    cnt = str(it['count']) if it.get('count') is not None else ''
    end = x0 + CW - L(cnt) - 1 if cnt else x0 + CW
    for xx in range(x+1, end): g.set(xx, y, '─', 'sdim' if sel else 'dim')
    if cnt: g.put(x0+CW-L(cnt), y, cnt, 'sdim' if sel else 'dim')

def keys_line(g, x, y, keys, maxx, help=True):
    first = True
    for k, lab, *rest in keys:
        need = (0 if first else 2) + L(k) + 1 + L(lab)
        if help and x + need + (6 if first else 8) > maxx: break
        if not first: x += 2
        x = g.put(x, y, k, rest[0] if rest else 'acc', None, True)
        x = g.put(x+1, y, lab, 'dim')
        first = False
    if help:
        if not first: x += 2
        x = g.put(x, y, '?', 'acc', None, True); g.put(x+1, y, 'keys', 'dim')

def panel(W, H, S):
    g = G(W, H)
    D = S.get('D', 6)
    # frame
    g.set(0, 0, '╭', 'frame', 'bg'); g.set(W-1, 0, '╮', 'frame', 'bg')
    g.set(0, H-1, '╰', 'frame', 'bg'); g.set(W-1, H-1, '╯', 'frame', 'bg')
    for x in range(1, W-1):
        g.set(x, 0, '─', 'frame', 'bg'); g.set(x, H-1, '─', 'frame', 'bg')
    for y in range(1, H-1):
        g.set(0, y, '│', 'frame', 'bg'); g.set(W-1, y, '│', 'frame', 'bg')
    x0, CW = 2, W-4
    foot = H-2; r2 = foot-1
    r1 = r2 - D - 1 if D else r2
    def rule(y):
        g.set(0, y, '├', 'frame', 'bg'); g.set(W-1, y, '┤', 'frame', 'bg')
        for x in range(1, W-1): g.set(x, y, '─', 'rule', 'panel')
    rule(2); rule(r2)
    if D: rule(r1)
    g.put(2, 0, ' ' + S.get('title', 'hako') + ' ', 'fg', 'bg', True)
    if S.get('status'):
        t, r = S['status']; t = ' ' + t + ' '
        fg, b = role_st(r, False)
        g.put(W-2-L(t), 0, t, fg, 'bg', True)
    # bottom edge
    edge = S.get('edge', [('o', 'options'), ('esc', 'close')])
    parts = [(' ', 0)]
    for i, (k, l) in enumerate(edge):
        if i: parts.append((' · ', 0))
        parts += [(k, 1), (' ' + l, 0)]
    parts.append((' ', 0))
    bx = W-2-sum(L(p) for p, _ in parts)
    for p, k in parts:
        bx = g.put(bx, H-1, p, 'acc' if k else 'dim', 'bg', bool(k))
    # filter row
    q = S.get('query')
    if S.get('input'):
        x = g.put(x0, 1, S['input'][0], 'acc', None, True)
        x = g.put(x+1, 1, S['input'][1], 'fg', None, True); g.set(x, 1, ' ', None, 'fg')
    elif q is None:
        x = g.put(x0, 1, '/', 'dim', None, True); g.put(x+1, 1, 'filter', 'dim')
    else:
        x = g.put(x0, 1, '/', 'acc', None, True); x = g.put(x+1, 1, q, 'fg', None, True)
        if S.get('typing'): g.set(x, 1, ' ', None, 'fg')
    if S.get('count'): g.put(x0+CW-L(S['count']), 1, S['count'], 'dim')
    # list
    top = 3
    Lh = r1 - top
    for i, it in enumerate(S.get('items', [])[:Lh]):
        y = top + i; k = it['k']
        if k == 'row': draw_row(g, x0, y, CW, it)
        elif k == 'head': draw_head(g, x0, y, CW, it)
        elif k == 'text': draw_segs(g, x0 + it.get('indent', 2), y, it['segs'], False, x0+CW)
    if S.get('scroll'):
        tp, th = S['scroll']
        for i in range(th): g.set(W-1, top+tp+i, '┃', 'fg', 'bg')
    # detail
    if D:
        for i, segs in enumerate(S.get('detail', [])[:D]):
            draw_segs(g, x0, r1+1+i, segs, False, x0+CW)
    # rule label above footer
    if S.get('rule'):
        x = 2
        x = g.put(x, r2, ' ', 'rule', 'panel')
        for t, r in S['rule']:
            if r == 'key': x = g.put(x, r2, t, 'acc', None, True)
            elif r == 'sp': 
                x = g.put(x, r2, ' ', 'rule'); x += 0
            else:
                fg, b = role_st(r, False); x = g.put(x, r2, t, fg, None, b)
        g.put(x, r2, ' ', 'rule', 'panel')
        if S.get('rule_right'):
            segs = S['rule_right']; w = segw(segs) + 2
            xr = W-2-w
            xr = g.put(xr, r2, ' ', 'rule')
            for t, r in segs:
                if r == 'key': xr = g.put(xr, r2, t, 'acc', None, True)
                else:
                    fg, b = role_st(r, False); xr = g.put(xr, r2, t, fg, None, b)
            g.put(xr, r2, ' ', 'rule')
    # footer
    if S.get('footer_text'):
        draw_segs(g, x0, foot, S['footer_text'], False, x0+CW)
    else:
        keys_line(g, x0, foot, S.get('keys', []), x0+CW, not S.get('ask'))
    if S.get('card'):
        draw_card(g, S['card'], W, H)
    return g

def draw_card(g, card, W, H):
    cw = card['w']; lines = card['lines']
    ch = len(lines) + 2
    cx = (W - cw)//2; cy = card.get('y', 2)
    g.fill(cx, cy, cw, ch, 'panel')
    g.set(cx, cy, '╭', 'card'); g.set(cx+cw-1, cy, '╮', 'card')
    g.set(cx, cy+ch-1, '╰', 'card'); g.set(cx+cw-1, cy+ch-1, '╯', 'card')
    for x in range(cx+1, cx+cw-1): g.set(x, cy, '─', 'card'); g.set(x, cy+ch-1, '─', 'card')
    for y in range(cy+1, cy+ch-1): g.set(cx, y, '│', 'card'); g.set(cx+cw-1, y, '│', 'card')
    g.put(cx+2, cy, ' keys ', 'fg', None, True)
    g.put(cx+2, cy+ch-1, ' any key ', 'dim')
    for i, ln in enumerate(lines):
        y = cy+1+i
        if ln[0] == '--':
            x = g.put(cx+2, y, ln[1], 'dim')
            for xx in range(x+1, cx+cw-2): g.set(xx, y, '─', 'dim')
            continue
        k, lab = ln[0], ln[1]
        g.put(cx+2, y, k, 'acc', None, True)
        g.put(cx+11, y, lab, 'fg')
        if len(ln) > 2:
            g.put(cx+cw-2-L(ln[2]), y, ln[2], 'dim')

def to_html(g):
    out = []
    for row in g.c:
        spans = []; cur = None; buf = []
        def flush():
            if buf:
                fg, bg, b = cur
                st = f'color:{C[fg]};background:{C[bg]}' + (';font-weight:700' if b else '')
                inner = ''.join(buf)
                spans.append(f'<span style="{st}">{inner}</span>')
        for ch, fg, bg, b in row:
            key = (fg, bg, b)
            if key != cur:
                flush(); buf = []; cur = key
            if ord(ch) < 128: buf.append(html.escape(ch))
            else: buf.append(f'<span class="w">{html.escape(ch)}</span>')
        flush()
        out.append('<div class="r">' + ''.join(spans) + '</div>')
    return '\n'.join(out)
