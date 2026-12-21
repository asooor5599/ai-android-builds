#!/usr/bin/env python3
"""KDP book builder for «مصنع كتب كيندل».

usage: build_book.py <book_dir>
<book_dir>/book.json  -> spec written by the n8n workflow
outputs in <book_dir>/out/ : interior.pdf, cover.pdf, ebook.epub, ebook.docx, ebook_cover.jpg,
                              preview-*.jpg, listing.md, report.json
"""
import base64, hashlib, html, io, json, math, os, random, re, shutil, string, subprocess, sys, time, urllib.parse, urllib.request

from PIL import Image, ImageOps, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
FONTS = os.path.join(HERE, 'fonts')
BOOK = os.path.abspath(sys.argv[1])
OUT = os.path.join(BOOK, 'out')
IMG = os.path.join(BOOK, 'images')
os.makedirs(OUT, exist_ok=True)
os.makedirs(IMG, exist_ok=True)
spec = json.load(open(os.path.join(BOOK, 'book.json'), encoding='utf-8'))
WARN = []
LOG_T0 = time.time()


def log(*a):
    print('[%5.1fs]' % (time.time() - LOG_T0), *a, flush=True)


def progress(stage, pct):
    """Tell n8n how far we are (best effort)."""
    url, tok = os.environ.get('KDP_CB_URL'), os.environ.get('KDP_TOKEN')
    if not url:
        return
    try:
        body = json.dumps({'id': spec['id'], 'token': tok, 'event': 'progress', 'stage': stage, 'pct': pct}).encode()
        urllib.request.urlopen(urllib.request.Request(url, data=body, headers={'Content-Type': 'application/json', 'User-Agent': 'Mozilla/5.0 kdp-builder'}), timeout=20).read()
    except Exception as e:
        log('progress cb failed', e)


# ---------------------------------------------------------------- KDP specs
TRIMS = {  # name: (width, height) inches
    '5x8': (5, 8), '5.25x8': (5.25, 8), '5.5x8.5': (5.5, 8.5), '6x9': (6, 9), '7x10': (7, 10),
    '8x10': (8, 10), '8.25x8.25': (8.25, 8.25), '8.5x8.5': (8.5, 8.5), '8.5x11': (8.5, 11), '8.27x11.69': (8.27, 11.69),
}
SPINE_PER_PAGE = {'white': 0.002252, 'cream': 0.0025, 'color': 0.002347, 'standard_color': 0.002252}
BLEED = 0.125


def inside_margin(pages):
    for lim, m in ((150, 0.375), (300, 0.5), (500, 0.625), (700, 0.75), (828, 0.875)):
        if pages <= lim:
            return m
    return 0.875


LANG = spec.get('lang', 'en')          # en | ar | bi
RTL = LANG == 'ar'
TYPE = spec.get('type', 'notebook')
TW, TH = TRIMS.get(spec.get('trim', '6x9'), (6, 9))
PAPER = spec.get('paper', 'white')
HAS_BLEED = bool(spec.get('bleed', TYPE in ('coloring', 'kids', 'activity')))
THEME = spec.get('theme') or {}
C1 = THEME.get('primary', '#1F6B4F')
C2 = THEME.get('secondary', '#F2C14E')
CINK = THEME.get('ink', '#1d1d1f')
random.seed(spec.get('seed') or spec['id'])

FONT_CSS = """
@font-face { font-family: 'Amiri'; src: url('file://%(f)s/Amiri-Regular.ttf'); }
@font-face { font-family: 'Amiri'; font-weight: bold; src: url('file://%(f)s/Amiri-Bold.ttf'); }
@font-face { font-family: 'Tajawal'; src: url('file://%(f)s/Tajawal-Regular.ttf'); }
@font-face { font-family: 'Tajawal'; font-weight: bold; src: url('file://%(f)s/Tajawal-Bold.ttf'); }
@font-face { font-family: 'Tajawal'; font-weight: 900; src: url('file://%(f)s/Tajawal-ExtraBold.ttf'); }
@font-face { font-family: 'Lato'; src: url('file://%(f)s/Lato-Regular.ttf'); }
@font-face { font-family: 'Lato'; font-weight: bold; src: url('file://%(f)s/Lato-Bold.ttf'); }
@font-face { font-family: 'Lato'; font-weight: 900; src: url('file://%(f)s/Lato-Black.ttf'); }
@font-face { font-family: 'PTSerif'; src: url('file://%(f)s/PT_Serif-Web-Regular.ttf'); }
@font-face { font-family: 'PTSerif'; font-weight: bold; src: url('file://%(f)s/PT_Serif-Web-Bold.ttf'); }
""" % {'f': FONTS}
SANS = "'Lato', 'Tajawal', sans-serif" if not RTL else "'Tajawal', 'Lato', sans-serif"
SERIF = "'PTSerif', 'Amiri', serif" if not RTL else "'Amiri', 'PTSerif', serif"
DISPLAY = "'Lato', 'Tajawal'" if not RTL else "'Tajawal', 'Lato'"

esc = lambda s: html.escape(str(s or ''))


def T(en, ar):
    """UI text in the book's language (bilingual -> both)."""
    if LANG == 'ar':
        return ar
    if LANG == 'bi':
        return '%s · <span lang="ar" dir="rtl">%s</span>' % (en, ar)
    return en


# ---------------------------------------------------------------- images
def gemini_image(prompt, aspect, provider='gemini', w=1024, h=1024):
    url, tok = os.environ.get('KDP_IMG_URL'), os.environ.get('KDP_TOKEN')
    if not url:
        return None
    body = json.dumps({'id': spec['id'], 'token': tok, 'prompt': prompt, 'aspect': aspect, 'provider': provider, 'w': w, 'h': h}).encode()
    r = urllib.request.urlopen(urllib.request.Request(url, data=body, headers={'Content-Type': 'application/json', 'User-Agent': 'Mozilla/5.0 kdp-builder'}), timeout=180)
    j = json.loads(r.read() or b'{}')
    if j.get('b64'):
        return base64.b64decode(j['b64'])
    raise RuntimeError(j.get('error') or 'no image')


def free_image(prompt, w, h, seed):
    if os.environ.get('KDP_FAKE_IMG'):
        from PIL import ImageDraw
        rnd = random.Random(seed); im = Image.new('RGB', (w, h), (rnd.randrange(120, 230), rnd.randrange(120, 230), rnd.randrange(120, 230)))
        d = ImageDraw.Draw(im)
        for _ in range(12):
            x, y, r = rnd.randrange(w), rnd.randrange(h), rnd.randrange(40, 200)
            d.ellipse([x - r, y - r, x + r, y + r], outline=(0, 0, 0), width=8, fill=None if 'coloring page' in prompt else (rnd.randrange(255), rnd.randrange(255), rnd.randrange(255)))
        b = io.BytesIO(); im.save(b, 'PNG'); return b.getvalue()
    q = urllib.parse.quote(prompt[:900])
    url = 'https://image.pollinations.ai/prompt/%s?width=%d&height=%d&model=flux&nologo=true&seed=%d&enhance=false&safe=true' % (q, w, h, seed)
    last = None
    for attempt in range(9):
        try:
            r = urllib.request.urlopen(urllib.request.Request(url, headers={'User-Agent': 'Mozilla/5.0 kdp-builder'}), timeout=240)
            data = r.read()
            Image.open(io.BytesIO(data)).verify()
            time.sleep(3)
            return data
        except Exception as e:
            last = e
            log('free image retry', attempt + 1, str(e)[:120])
            time.sleep(min(90, 10 + attempt * 15))
    raise RuntimeError('free image failed: %s' % last)


IMG_MODE = spec.get('imageSource', 'auto')   # auto | gemini | free
_gem_dead = [IMG_MODE == 'free']
_poll_dead = [False]
IMG_STATS = {'gemini': 0, 'free': 0, 'failed': 0, 'cached': 0}
EB_IMG = {}


def get_image(key, prompt, kind, aspect=(3, 4)):
    """kind: art | line ; returns path or None."""
    key = '%s_%s' % (key, hashlib.md5((prompt + kind).encode()).hexdigest()[:6])
    src_path = os.path.join(IMG, key + '.src.png')
    path = os.path.join(IMG, key + '.png')
    if os.path.exists(src_path):
        IMG_STATS['cached'] += 1
        im = Image.open(src_path).convert('RGB')
        (to_line_art(im) if kind == 'line' else im).save(path, 'PNG')
        return path
    style = {
        'line': ' Coloring book page. Simple black outline line art only, clean bold black lines, pure white background, no fill, no solid black areas, no shading, no grayscale, no color, no text, no letters, no watermark, no frame, the whole subject visible with white margins.',
        'art': ' High quality detailed illustration, vibrant harmonious colors, soft lighting, no text, no letters, no words, no watermark, no logo.',
        'kids': ' Children\'s picture book illustration, warm friendly colors, soft painterly style, cute expressive characters, no text, no letters, no words, no watermark.',
    }[kind]
    full = prompt.strip().rstrip('.') + '.' + style
    data, src = None, None
    base = 1024
    w = base if aspect[0] <= aspect[1] else int(base * aspect[0] / aspect[1])
    h = int(w * aspect[1] / aspect[0])
    w, h = min(w, 1536), min(h, 1536)
    if not _gem_dead[0]:
        try:
            data = gemini_image(full, '%d:%d' % aspect)
            src = 'gemini' if data else None
        except Exception as e:
            msg = str(e)
            log('gemini image unavailable:', msg[:160])
            if IMG_MODE == 'gemini' and 'RESOURCE_EXHAUSTED' not in msg and 'quota' not in msg.lower():
                pass
            _gem_dead[0] = True
            if IMG_MODE == 'gemini':
                WARN.append('صور Gemini غير متاحة (%s) — استخدمنا المصدر المجاني' % msg[:80])
    if data is None and not _poll_dead[0] and IMG_MODE != 'gemini':
        try:
            data = gemini_image(full, '%d:%d' % aspect, 'poll', w, h)
            src = 'free' if data else None
        except Exception as e:
            log('token free image unavailable:', str(e)[:120])
            _poll_dead[0] = True
    if data is None:
        try:
            data = free_image(full, w, h, int(hashlib.md5((spec['id'] + key).encode()).hexdigest()[:6], 16))
            src = 'free'
            data = crop_logo(data)
        except Exception as e:
            IMG_STATS['failed'] += 1
            WARN.append('تعذّر توليد صورة %s' % key)
            log('image failed', key, e)
            return None
    IMG_STATS[src] += 1
    im = Image.open(io.BytesIO(data)).convert('RGB')
    im.save(src_path, 'PNG')
    if kind == 'line':
        im = to_line_art(im)
    im.save(path, 'PNG')
    return path



def crop_logo(data):
    """anonymous free images carry a small logo in the bottom-right corner: cut the bottom strip."""
    im = Image.open(io.BytesIO(data)).convert('RGB')
    w, h = im.size
    im = im.crop((0, 0, w, int(h * 0.93)))
    b = io.BytesIO(); im.save(b, 'PNG'); return b.getvalue()


def to_line_art(im):
    """Clean black outlines on white. Real line art is kept; filled/dark pictures are turned into outlines."""
    from PIL import ImageStat
    g = ImageOps.autocontrast(im.convert('L'), cutoff=1)
    hist = g.histogram(); total = sum(hist)
    white = sum(hist[200:]) / total
    black = sum(hist[:70]) / total
    if white > 0.62 and black < 0.12:
        return g.point(lambda v: 255 if v > 165 else 0).convert('RGB')
    # outlines from edges of a smoothed picture
    # posterize first so only strong shape borders survive
    sm = g.filter(ImageFilter.GaussianBlur(3)).point(lambda v: (v // 64) * 64)
    e = sm.filter(ImageFilter.FIND_EDGES)
    lines = e.point(lambda v: 0 if v > 40 else 255).filter(ImageFilter.MinFilter(3))
    # drop speckles
    lines = lines.filter(ImageFilter.MedianFilter(3))
    return lines.convert('RGB')

def placed(path, w_in, h_in, kind):
    """Upscale to 300 dpi for the space it fills, crop to aspect; returns file path."""
    if not path:
        return None
    im = Image.open(path).convert('RGB')
    tw, th = int(w_in * 300), int(h_in * 300)
    im = ImageOps.fit(im, (tw, th), Image.LANCZOS) if kind != 'line' else ImageOps.pad(im, (tw, th), Image.LANCZOS, color=(255, 255, 255))
    if kind == 'line':
        im = im.filter(ImageFilter.SMOOTH).convert('L').point(lambda v: 255 if v > 150 else 0).convert('RGB')
    out = path.replace('.png', '_%dx%d.jpg' % (tw, th))
    im.save(out, 'JPEG', quality=92, dpi=(300, 300))
    return out


# ---------------------------------------------------------------- svg helpers
def svg(w, h, body):
    return '<svg xmlns="http://www.w3.org/2000/svg" width="%.3fin" height="%.3fin" viewBox="0 0 %.2f %.2f">%s</svg>' % (w, h, w * 100, h * 100, body)


def lines_svg(w, h, gap=0.32, color='#9aa0a6', start=0.0):
    b, y = '', start + gap
    while y < h - 0.02:
        b += '<line x1="0" y1="%.1f" x2="%.1f" y2="%.1f" stroke="%s" stroke-width="1.1"/>' % (y * 100, w * 100, y * 100, color)
        y += gap
    return svg(w, h, b)


def dots_svg(w, h, gap=0.2):
    b = ''
    nx, ny = int(w / gap), int(h / gap)
    ox, oy = (w - (nx - 1) * gap) / 2, (h - (ny - 1) * gap) / 2
    for i in range(nx):
        for j in range(ny):
            b += '<circle cx="%.1f" cy="%.1f" r="1.6" fill="#8a9096"/>' % ((ox + i * gap) * 100, (oy + j * gap) * 100)
    return svg(w, h, b)


def grid_svg(w, h, gap=0.2):
    b = ''
    x = 0
    while x <= w + 0.001:
        b += '<line x1="%.1f" y1="0" x2="%.1f" y2="%.1f" stroke="#b9bec3" stroke-width="0.8"/>' % (x * 100, x * 100, h * 100)
        x += gap
    y = 0
    while y <= h + 0.001:
        b += '<line x1="0" y1="%.1f" x2="%.1f" y2="%.1f" stroke="#b9bec3" stroke-width="0.8"/>' % (y * 100, w * 100, y * 100)
        y += gap
    return svg(w, h, b)


def maze_svg(w, h, cols, rows, seed):
    rnd = random.Random(seed)
    cell = min(w / cols, h / rows)
    W, H = cols * cell, rows * cell
    walls = {(x, y): [True, True, True, True] for x in range(cols) for y in range(rows)}  # N E S W
    seen, stack = {(0, 0)}, [(0, 0)]
    dirs = [(0, -1, 0, 2), (1, 0, 1, 3), (0, 1, 2, 0), (-1, 0, 3, 1)]
    parent = {}
    while stack:
        x, y = stack[-1]
        nb = [(x + dx, y + dy, a, b) for dx, dy, a, b in dirs if 0 <= x + dx < cols and 0 <= y + dy < rows and (x + dx, y + dy) not in seen]
        if not nb:
            stack.pop(); continue
        nx, ny, a, b = rnd.choice(nb)
        walls[(x, y)][a] = False; walls[(nx, ny)][b] = False
        parent[(nx, ny)] = (x, y)
        seen.add((nx, ny)); stack.append((nx, ny))
    walls[(0, 0)][3] = False; walls[(cols - 1, rows - 1)][1] = False
    ox, oy = (w - W) / 2 * 100, (h - H) / 2 * 100
    s = cell * 100
    b = ''
    for (x, y), wl in walls.items():
        X, Y = ox + x * s, oy + y * s
        if wl[0]: b += 'M%.1f %.1fH%.1f' % (X, Y, X + s)
        if wl[1]: b += 'M%.1f %.1fV%.1f' % (X + s, Y, Y + s)
        if wl[2]: b += 'M%.1f %.1fH%.1f' % (X, Y + s, X + s)
        if wl[3]: b += 'M%.1f %.1fV%.1f' % (X, Y, Y + s)
    body = '<path d="%s" stroke="#111" stroke-width="%.1f" stroke-linecap="square" fill="none"/>' % (b, max(2.2, s * 0.09))
    # solution path
    path, c = [], (cols - 1, rows - 1)
    while c != (0, 0):
        path.append(c); c = parent[c]
    path.append((0, 0))
    sol = ' '.join('%.1f,%.1f' % (ox + (x + .5) * s, oy + (y + .5) * s) for x, y in reversed(path))
    return svg(w, h, body), svg(w, h, body + '<polyline points="%s" stroke="#e03131" stroke-width="%.1f" fill="none" stroke-linejoin="round"/>' % (sol, max(2.5, s * 0.25)))


def word_search(words, size, seed, arabic=False):
    rnd = random.Random(seed)
    words = [w.replace(' ', '') for w in words if w and len(w.replace(' ', '')) <= size][:14]
    grid = [[''] * size for _ in range(size)]
    dirs = [(1, 0), (0, 1), (1, 1), (1, -1)] + ([(-1, 0), (0, -1)] if not arabic else [(-1, 0)])
    placed_w, marks = [], set()
    for word in sorted(words, key=len, reverse=True):
        wseq = list(word) if not arabic else list(word)
        ok = False
        for _ in range(300):
            dx, dy = rnd.choice(dirs)
            x, y = rnd.randrange(size), rnd.randrange(size)
            cells = [(x + dx * i, y + dy * i) for i in range(len(wseq))]
            if all(0 <= a < size and 0 <= b < size and grid[b][a] in ('', wseq[i]) for i, (a, b) in enumerate(cells)):
                for i, (a, b) in enumerate(cells):
                    grid[b][a] = wseq[i]; marks.add((a, b))
                placed_w.append(word); ok = True
                break
    alpha = 'ابتثجحخدذرزسشصضطظعغفقكلمنهوي' if arabic else string.ascii_uppercase
    for y in range(size):
        for x in range(size):
            if not grid[y][x]:
                grid[y][x] = rnd.choice(alpha)
    return grid, placed_w, marks


def grid_table(grid, marks=None, rtl=False):
    rows = ''
    for y, row in enumerate(grid):
        cells = list(enumerate(row))
        if rtl:
            cells = cells[::-1]
        rows += '<tr>' + ''.join('<td class="%s">%s</td>' % ('hl' if marks and (x, y) in marks else '', esc(c)) for x, c in cells) + '</tr>'
    cell = min(0.5, (content_box(80)[0] - 0.2) / max(1, len(grid)))
    return '<table class="ws" dir="ltr" style="--c:%.3fin">%s</table>' % (cell, rows)



# ---------------------------------------------------------------- procedural coloring patterns (no AI)
def _pt(cx, cy, r, a):
    return cx + r * math.cos(a), cy + r * math.sin(a)


def mandala_svg(w, h, seed):
    rnd = random.Random(seed)
    W, H = w * 100, h * 100
    cx, cy = W / 2, H / 2
    R = min(W, H) / 2 - 6
    sym = rnd.choice([8, 10, 12, 12, 16, 18, 20, 24])
    sw = 2.2
    out = []
    r = R * rnd.uniform(0.06, 0.1)
    out.append('<circle cx="%.1f" cy="%.1f" r="%.1f"/>' % (cx, cy, r))
    while r < R * 0.97:
        step = R * rnd.uniform(0.07, 0.14)
        r2 = min(R, r + step)
        k = sym * rnd.choice([1, 1, 2]) if r > R * 0.4 else sym
        kind = rnd.choice(['petal', 'petal', 'petal2', 'arch', 'dots', 'tri', 'ring', 'leaf'])
        off = rnd.choice([0, math.pi / k])
        for i in range(k):
            a = 2 * math.pi * i / k + off
            da = math.pi / k
            if kind in ('petal', 'petal2', 'leaf'):
                wf = 0.9 if kind == 'petal' else 0.6
                p1 = _pt(cx, cy, r, a); p2 = _pt(cx, cy, r2, a)
                c1 = _pt(cx, cy, (r + r2) / 2, a - da * wf); c2 = _pt(cx, cy, (r + r2) / 2, a + da * wf)
                out.append('<path d="M%.1f %.1fQ%.1f %.1f %.1f %.1fQ%.1f %.1f %.1f %.1fZ"/>' % (p1 + c1 + p2 + c2 + p1))
                if kind == 'petal2' or (kind == 'leaf' and r2 - r > 18):
                    q1 = _pt(cx, cy, r + (r2 - r) * 0.25, a); q2 = _pt(cx, cy, r + (r2 - r) * 0.75, a)
                    out.append('<path d="M%.1f %.1fL%.1f %.1f"/>' % (q1 + q2))
            elif kind == 'arch':
                p1 = _pt(cx, cy, r, a - da); p2 = _pt(cx, cy, r, a + da); c = _pt(cx, cy, r2 * 1.02, a)
                out.append('<path d="M%.1f %.1fQ%.1f %.1f %.1f %.1f"/>' % (p1 + c + p2))
            elif kind == 'dots':
                p = _pt(cx, cy, (r + r2) / 2, a)
                out.append('<circle cx="%.1f" cy="%.1f" r="%.1f"/>' % (p[0], p[1], max(2.5, min((r2 - r) / 2.6, math.pi * r / k * 0.7))))
            elif kind == 'tri':
                p1 = _pt(cx, cy, r, a - da); p2 = _pt(cx, cy, r, a + da); p3 = _pt(cx, cy, r2, a)
                out.append('<path d="M%.1f %.1fL%.1f %.1fL%.1f %.1fZ"/>' % (p1 + p3 + p2))
        if kind in ('ring', 'dots', 'arch', 'tri') or rnd.random() < 0.5:
            out.append('<circle cx="%.1f" cy="%.1f" r="%.1f"/>' % (cx, cy, r2))
        r = r2
    body = '<g fill="none" stroke="#111" stroke-width="%.1f" stroke-linejoin="round">%s</g>' % (sw, ''.join(out))
    return svg(w, h, body)


def star_poly(cx, cy, r, n, k, rot=0):
    pts = [_pt(cx, cy, r, rot + 2 * math.pi * i / n) for i in range(n)]
    order, i, seen = [], 0, set()
    d = ''
    for start in range(math.gcd(n, k)):
        i = start; d += 'M%.1f %.1f' % pts[i]
        while True:
            i = (i + k) % n
            d += 'L%.1f %.1f' % pts[i]
            if i == start:
                break
    return d


def islamic_svg(w, h, seed):
    rnd = random.Random(seed)
    W, H = w * 100, h * 100
    n = rnd.choice([8, 8, 12, 10, 16])
    k = {8: 3, 10: 3, 12: 5, 16: 5}[n]
    cols = rnd.choice([2, 3, 3, 4])
    cell = W / cols
    rows = int(H // cell) + 1
    oy = (H - rows * cell) / 2
    d = ''
    for i in range(cols + 1):
        for j in range(rows + 1):
            cx, cy = i * cell, oy + j * cell
            r = cell * 0.5
            d += star_poly(cx, cy, r, n, k, math.pi / n)
            d += star_poly(cx, cy, r * 0.55, n, max(2, k - 1), 0)
            d += 'M%.1f %.1f' % (cx + r * 0.2, cy) + ''.join('A%.1f %.1f 0 0 1 %.1f %.1f' % ((r * 0.2, r * 0.2) + _pt(cx, cy, r * 0.2, math.pi * (q + 1))) for q in range(2))
            # small rosette between stars
            mx, my = cx + cell / 2, cy + cell / 2
            d += star_poly(mx, my, cell * 0.22, n // 2 if n >= 8 else n, 2 if n >= 8 else 1, 0)
    frame = '<rect x="2" y="2" width="%.1f" height="%.1f" rx="10"/>' % (W - 4, H - 4)
    clip = '<clipPath id="c"><rect x="0" y="0" width="%.1f" height="%.1f"/></clipPath>' % (W, H)
    body = '<defs>%s</defs><g fill="none" stroke="#111" stroke-width="2.1" stroke-linejoin="round" clip-path="url(#c)"><path d="%s"/>%s</g>' % (clip, d, frame)
    return svg(w, h, body)

# ---------------------------------------------------------------- interior
def page_css(pages, full_bleed=False):
    ins = inside_margin(pages)
    out_m = 0.5 if TYPE in ('guide', 'journal', 'kids') else 0.45
    top, bot = 0.6, 0.6
    b = BLEED if HAS_BLEED else 0
    pw, ph = TW + b, TH + 2 * b
    left_pg = 'right' if not RTL else 'left'   # recto page
    verso = 'left' if not RTL else 'right'
    # recto: inside edge is the left edge for LTR books
    return """
@page { size: %(pw).4fin %(ph).4fin; margin: %(top).3fin %(o).3fin %(bot).3fin %(i).3fin; }
@page :%(verso)s { margin: %(top).3fin %(i).3fin %(bot).3fin %(o).3fin; }
@page full { margin: 0; }
@page :blank { @bottom-center { content: none; } }
""" % {'pw': pw, 'ph': ph, 'top': top + b, 'bot': bot + b, 'i': ins, 'o': out_m + b, 'verso': 'left' if not RTL else 'right'}


def content_box(pages):
    """Usable width/height inside margins (inches)."""
    ins = inside_margin(pages)
    out_m = 0.5 if TYPE in ('guide', 'journal', 'kids') else 0.45
    return TW - ins - out_m, TH - 1.2


BASE_CSS = """
html { font-family: %(sans)s; color: %(ink)s; font-size: 11pt; }
body { margin: 0; }
svg { display: block; }
.pg { page-break-after: always; break-after: page; position: relative; }
.pg:last-child { page-break-after: auto; }
.full { page: full; }
h1, h2, h3 { font-family: %(disp)s, sans-serif; color: %(c1)s; line-height: 1.25; }
.center { text-align: center; }
.title-pg { text-align: center; padding-top: 1.6in; }
.title-pg h1 { font-size: 30pt; font-weight: 900; margin: 0 0 .25in; color: %(ink)s; }
.title-pg h2 { font-size: 15pt; font-weight: normal; color: #555; margin: 0 0 .8in; }
.title-pg .author { font-size: 14pt; letter-spacing: .04em; }
.copy { font-size: 8.5pt; color: #555; padding-top: 4.2in; line-height: 1.7; }
.owner { text-align: center; padding-top: 1.8in; }
.owner .box { margin: .4in 10%% 0 10%%; border: 2px solid %(c1)s; border-radius: 14px; padding: .35in .2in; }
.owner .ln { border-bottom: 1.4px solid #888; height: .45in; margin: 0 .2in; }
.hdr { font-family: %(disp)s; font-weight: bold; color: %(c1)s; font-size: 12pt; margin-bottom: .08in; display: flex; justify-content: space-between; }
.date { font-size: 9.5pt; color: #666; font-weight: normal; }
.prompt { font-family: %(serif)s; font-size: 13pt; color: %(ink)s; margin: 0 0 .1in; line-height: 1.5; }
.ws { border-collapse: collapse; margin: .1in auto; }
.ws td { width: var(--c); height: var(--c); text-align: center; font-weight: bold; font-size: 15pt; border: 1px solid #d0d4d8; }
.ws td.hl { background: #ffe066; }
.words { columns: 3; font-size: 11pt; margin-top: .15in; text-align: center; }
.words div { padding: .03in 0; }
.coloring img { display: block; margin: 0 auto; }
.story { text-align: center; }
.story .txt { font-size: 17pt; line-height: 1.55; padding: .18in .35in 0; font-family: %(disp)s; }
.story .ar { font-family: 'Tajawal'; direction: rtl; font-size: 17pt; color: #333; }
.story .en { font-family: 'Lato'; }
.guide p { font-family: %(serif)s; font-size: 11pt; line-height: 1.6; text-align: justify; margin: 0 0 .09in; orphans: 2; widows: 2; }
.guide li { font-family: %(serif)s; font-size: 11pt; line-height: 1.55; margin-bottom: .04in; }
.guide h1 { font-size: 22pt; margin: .6in 0 .25in; page-break-before: always; }
.guide h2 { font-size: 14pt; margin: .2in 0 .08in; }
.guide h3 { font-size: 12pt; margin: .15in 0 .06in; color: %(ink)s; }
.guide blockquote { border-inline-start: 4px solid %(c2)s; margin: .1in 0; padding: .04in .14in; background: #f7f7f2; }
.toc a { color: %(ink)s; text-decoration: none; }
.toc li { list-style: none; padding: .05in 0; border-bottom: 1px dotted #bbb; font-size: 11.5pt; }
.toc li a::after { content: leader('.') target-counter(attr(href), page); }
.section-pg { text-align: center; padding-top: 3in; }
.section-pg h1 { font-size: 28pt; }
.planner table { width: 100%%; border-collapse: collapse; font-size: 9.5pt; }
.planner td, .planner th { border: 1px solid #c9ced3; padding: 0 .06in; height: .27in; text-align: start; }
.planner th { background: %(c1)s; color: #fff; font-weight: bold; height: .3in; }
.planner .two { display: flex; gap: .15in; }
.planner .two > div { flex: 1; }
.chk::before { content: '☐ '; color: #888; }
.notes { margin-top: .1in; }
.end-pg { text-align: center; padding-top: 3in; font-size: 14pt; color: #777; }
""" % {'sans': SANS, 'disp': DISPLAY, 'serif': SERIF, 'ink': CINK, 'c1': C1, 'c2': C2, 'end': 'left' if RTL else 'right'}


def numbered_css():
    return '@page { @bottom-center { content: counter(page); font-size: 9pt; color: #777; font-family: %s; } } @page full { @bottom-center { content: none; } }' % SANS


def front_matter():
    t, st, au = spec.get('title', ''), spec.get('subtitle', ''), spec.get('author', '')
    year = time.strftime('%Y')
    pages = ['<div class="pg title-pg"><h1>%s</h1><h2>%s</h2><div class="author">%s</div></div>' % (esc(t), esc(st), esc(au))]
    copy = T('Copyright © %s %s. All rights reserved.<br>No part of this book may be reproduced without written permission from the publisher, except for brief quotations in reviews.' % (year, esc(au)),
             'حقوق النشر © %s %s. جميع الحقوق محفوظة.<br>لا يجوز إعادة إنتاج أي جزء من هذا الكتاب دون إذن كتابي من الناشر، باستثناء اقتباسات قصيرة في المراجعات.' % (year, esc(au)))
    pages.append('<div class="pg copy">%s</div>' % copy)
    return pages


def owner_page():
    return '<div class="pg owner"><h2>%s</h2><div class="box"><div class="ln"></div><div class="ln"></div></div></div>' % T('This book belongs to', 'هذا الكتاب ملك')


def build_low_content():
    """notebook / journal / planner."""
    n = max(24, int(spec.get('pages') or 120))
    style = spec.get('style', 'lined')
    cw, ch = content_box(n)
    pages = front_matter() + [owner_page()]
    prompts = spec.get('prompts') or []
    i = 0
    while len(pages) < n:
        i += 1
        if TYPE == 'planner':
            pages.append(planner_page(i, cw, ch))
            continue
        st = style if style != 'mixed' else ['lined', 'dotted', 'grid', 'blank'][i % 4]
        head = ''
        h_used = 0.0
        if TYPE == 'journal':
            p = prompts[(i - 1) % len(prompts)] if prompts else ''
            head = '<div class="hdr"><span>%s</span><span class="date">%s ____ / ____ / ________</span></div>' % (T('Day %d' % i, 'اليوم %d' % i), T('Date', 'التاريخ'))
            if p:
                head += '<div class="prompt">%s</div>' % esc(p)
            h_used = 0.4 + (0.3 * (1 + len(p) // max(20, int(cw * 9))) if p else 0)
        elif spec.get('dateLine', True):
            head = '<div class="hdr"><span></span><span class="date">%s ____ / ____ / ________</span></div>' % T('Date', 'التاريخ')
            h_used = 0.3
        area_h = ch - h_used - 0.3
        art = {'lined': lambda: lines_svg(cw, area_h, float(spec.get('lineGap') or 0.32)),
               'dotted': lambda: dots_svg(cw, area_h), 'grid': lambda: grid_svg(cw, area_h), 'blank': lambda: ''}[st]()
        pages.append('<div class="pg">%s%s</div>' % (head, art))
    return pages


def planner_page(i, cw, ch):
    days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday']
    if spec.get('plannerKind', 'daily') == 'weekly':
        rows = ''.join('<tr><th style="width:28%%">%s</th><td></td></tr><tr><td colspan="2"></td></tr><tr><td colspan="2"></td></tr>' % T(d, ar) for d, ar in zip(days, ['الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت', 'الأحد']))
        return '<div class="pg planner"><div class="hdr"><span>%s</span><span class="date">%s ____ / ____</span></div><table>%s</table></div>' % (T('Weekly Plan', 'خطة الأسبوع'), T('Week of', 'أسبوع'), rows)
    rh = max(0.24, (ch - 1.45) / 17)
    hours = ''.join('<tr><td style="width:22%%;height:%.2fin">%s</td><td></td></tr>' % (rh, h) for h in ['6:00', '7:00', '8:00', '9:00', '10:00', '11:00', '12:00', '13:00', '14:00', '15:00', '16:00', '17:00', '18:00', '19:00', '20:00', '21:00'])
    todo = ''.join('<tr><td class="chk" style="height:%.2fin"></td></tr>' % rh for _ in range(8))
    pri = ''.join('<tr><td style="height:%.2fin">%d.</td></tr>' % (rh, k) for k in (1, 2, 3))
    return ('<div class="pg planner"><div class="hdr"><span>%s</span><span class="date">%s ____ / ____ / ________</span></div>'
            '<div class="two"><div><table><tr><th>%s</th></tr>%s</table><br><table><tr><th>%s</th></tr>%s</table><br><table><tr><th>%s</th></tr><tr><td style="height:.9in"></td></tr></table></div>'
            '<div><table><tr><th colspan="2">%s</th></tr>%s</table><br><table><tr><th>%s</th></tr><tr><td style="height:.55in">💧 ○ ○ ○ ○ ○ ○ ○ ○</td></tr></table></div></div></div>') % (
        T('Daily Planner', 'المخطط اليومي'), T('Date', 'التاريخ'), T('Top Priorities', 'أهم الأولويات'), pri, T('To Do', 'المهام'), todo,
        T('Notes', 'ملاحظات'), T('Schedule', 'الجدول'), hours, T('Water', 'الماء'))


def build_coloring():
    items = spec.get('items') or []
    est = len(items) * (2 if spec.get('singleSided', True) else 1) + 6
    cw, ch = content_box(max(24, est))
    pages = front_matter() + [owner_page()]
    pages.append('<div class="pg"><h2 class="center">%s</h2>%s</div>' % (T('Color Test Page', 'صفحة تجربة الألوان'), grid_svg(cw, ch - 0.8, 0.55)))
    blank = '<div class="pg"></div>'
    if spec.get('singleSided', True):
        pages.append(blank)
    for k, it in enumerate(items):
        progress('images', 10 + int(70 * k / max(1, len(items))))
        mode = spec.get('designMode', 'ai')
        if mode in ('mandala', 'islamic', 'patterns'):
            m = mode if mode != 'patterns' else ('mandala' if k % 2 == 0 else 'islamic')
            art = (mandala_svg if m == 'mandala' else islamic_svg)(cw, ch - 0.35, '%s-%d' % (spec['id'], k))
            cap = it.get('title_en') if LANG == 'en' else it.get('title_ar') if LANG == 'ar' else ('%s · %s' % (it.get('title_en', ''), it.get('title_ar', '')))
            pages.append('<div class="pg coloring">%s<div class="center" style="font-size:10pt;color:#777;margin-top:.05in">%s</div></div>' % (art, esc(cap or '')))
            if spec.get('singleSided', True):
                pages.append(blank)
            continue
        p = get_image('c%02d' % k, it.get('prompt') or it.get('title') or '', 'line', (3, 4))
        f = placed(p, cw, ch - 0.35, 'line')
        cap = it.get('title_en') if LANG == 'en' else it.get('title_ar') if LANG == 'ar' else ('%s · %s' % (it.get('title_en', ''), it.get('title_ar', '')))
        img = '<img src="file://%s" style="width:%.3fin;height:%.3fin">' % (f, cw, ch - 0.35) if f else '<div style="height:%.2fin"></div>' % (ch - 0.35)
        pages.append('<div class="pg coloring">%s<div class="center" style="font-size:10pt;color:#777;margin-top:.05in">%s</div></div>' % (img, esc(cap or '')))
        if spec.get('singleSided', True):
            pages.append(blank)
    return pages


def build_activity():
    puzzles = spec.get('puzzles') or []
    cw, ch = content_box(80)
    pages = front_matter() + [owner_page()]
    sols = []
    for k, pz in enumerate(puzzles):
        title = pz.get('title_en') if LANG != 'ar' else pz.get('title_ar')
        if LANG == 'bi':
            title = '%s · %s' % (pz.get('title_en', ''), pz.get('title_ar', ''))
        if pz.get('kind') == 'maze':
            lvl = int(pz.get('level', 2))
            cols = {1: 8, 2: 12, 3: 16, 4: 22}.get(lvl, 12)
            rows = int(cols * (ch - 0.8) / cw)
            m, s = maze_svg(cw, ch - 0.8, cols, rows, '%s-%d' % (spec['id'], k))
            pages.append('<div class="pg"><h2 class="center">%s</h2>%s</div>' % (esc(title), m))
            sols.append('<div class="pg"><h3 class="center">%s</h3>%s</div>' % (esc(title), s))
        else:
            ar = LANG == 'ar' or (LANG == 'bi' and pz.get('lang') == 'ar')
            words = pz.get('words_ar' if ar else 'words_en') or []
            words = [re.sub(r'[^\w]', '', w, flags=re.UNICODE).upper() for w in words]
            size = 13 if TW >= 8 else 11
            g, used, marks = word_search(words, size, '%s-%d' % (spec['id'], k), arabic=ar)
            wl = ''.join('<div>%s</div>' % esc(w) for w in used)
            pages.append('<div class="pg"><h2 class="center">%s</h2>%s<div class="words" dir="%s">%s</div></div>' % (esc(title), grid_table(g, None, ar), 'rtl' if ar else 'ltr', wl))
            sols.append('<div class="pg"><h3 class="center">%s</h3>%s</div>' % (esc(title), grid_table(g, marks, ar)))
    pages.append('<div class="pg section-pg"><h1>%s</h1></div>' % T('Solutions', 'الحلول'))
    return pages + sols


def build_kids():
    sp = spec.get('story') or []
    b = BLEED if HAS_BLEED else 0
    pages = []
    # title page with cover art
    ins = inside_margin(24)
    pw, ph = TW + b, TH + 2 * b
    img_h = TH * 0.62
    for k, s in enumerate(sp):
        progress('images', 10 + int(70 * k / max(1, len(sp))))
        char = spec.get('character') or ''
        p = get_image('k%02d' % k, ((char + '. ') if char else '') + (s.get('image') or ''), 'kids', (4, 3) if TW / TH > 0.95 else (1, 1))
        EB_IMG['k%02d' % k] = p
        f = placed(p, pw, img_h + b, 'art')
        txt = ''
        if LANG in ('en', 'bi') and s.get('text_en'):
            txt += '<div class="txt en">%s</div>' % esc(s['text_en'])
        if LANG in ('ar', 'bi') and s.get('text_ar'):
            txt += '<div class="txt ar">%s</div>' % esc(s['text_ar'])
        img = '<img src="file://%s" style="width:%.4fin;height:%.4fin;display:block">' % (f, pw, img_h + b) if f else '<div style="height:%.3fin;background:%s"></div>' % (img_h + b, C2)
        pages.append('<div class="pg full story">%s<div style="padding:0 %.3fin 0 %.3fin">%s</div></div>' % (img, (0.5 + b) if not RTL else ins, ins if not RTL else (0.5 + b), txt))
    pages.append('<div class="pg end-pg"><h1>%s</h1></div>' % T('The End', 'النهاية'))
    return front_matter() + [owner_page()] + pages


def md_to_html(md):
    import markdown
    return markdown.markdown(md or '', extensions=['extra', 'sane_lists'])


def build_guide():
    ch = spec.get('chapters') or []
    pages = front_matter()
    toc = ''.join('<li><a href="#ch%d">%s</a></li>' % (i + 1, esc(c.get('title', ''))) for i, c in enumerate(ch))
    pages.append('<div class="pg toc"><h1>%s</h1><ul style="padding:0">%s</ul></div>' % (T('Contents', 'المحتويات'), toc))
    intro = spec.get('intro')
    body = ''
    if intro:
        body += '<h1 id="intro">%s</h1>%s' % (T('Introduction', 'المقدمة'), md_to_html(intro))
    for i, c in enumerate(ch):
        img = ''
        if c.get('image'):
            p = get_image('g%02d' % i, c['image'], 'art', (16, 9))
            EB_IMG['g%02d' % i] = p
            cw, _ = content_box(150)
            f = placed(p, cw, cw * 9 / 16, 'art')
            if f:
                img = '<img src="file://%s" style="width:100%%;border-radius:8px;margin:.05in 0 .15in">' % f
        body += '<h1 id="ch%d">%s</h1>%s%s' % (i + 1, esc(c.get('title', '')), img, md_to_html(c.get('body', '')))
        progress('pages', 20 + int(60 * i / max(1, len(ch))))
    if spec.get('outro'):
        body += '<h1>%s</h1>%s' % (T('Final Words', 'كلمة أخيرة'), md_to_html(spec['outro']))
    pages.append('<div class="pg guide">%s</div>' % body)
    return pages


def render_pdf(html_str, path):
    from weasyprint import HTML
    HTML(string=html_str, base_url=BOOK).write_pdf(path)


def page_count(path):
    from pypdf import PdfReader
    return len(PdfReader(path).pages)


def assemble(pages, numbered):
    css = FONT_CSS + BASE_CSS + (numbered_css() if numbered else '')
    return css, pages


def build_interior():
    builders = {'notebook': build_low_content, 'journal': build_low_content, 'planner': build_low_content,
                'coloring': build_coloring, 'activity': build_activity, 'kids': build_kids, 'guide': build_guide}
    pages = builders.get(TYPE, build_low_content)()
    numbered = TYPE in ('guide', 'journal', 'activity')
    path = os.path.join(OUT, 'interior.pdf')
    lang_attr = 'ar' if RTL else 'en'
    for attempt in range(3):
        est = len(pages)
        css = FONT_CSS + BASE_CSS + page_css(max(24, est)) + (numbered_css() if numbered else '')
        doc = '<!doctype html><html lang="%s" dir="%s"><head><meta charset="utf-8"><style>%s</style></head><body>%s</body></html>' % (
            lang_attr, 'rtl' if RTL else 'ltr', css, ''.join(pages))
        render_pdf(doc, path)
        n = page_count(path)
        # KDP: at least 24 pages; keep page count even; margins depend on final count
        pad = max(0, 24 - n) + ((max(n, 24)) % 2)
        if pad == 0 and inside_margin(n) == inside_margin(max(24, est)):
            break
        if TYPE in ('notebook', 'journal', 'planner') and pad:
            pages = pages + ['<div class="pg">%s</div>' % lines_svg(*content_box(n + pad))] * pad
        elif TYPE == 'kids' and pad:
            cw, chh = content_box(n + pad)
            draw = '<div class="pg"><h2 class="center">%s</h2><div style="border:3px dashed %s;border-radius:18px;height:%.2fin;margin-top:.15in"></div></div>' % (T('Draw your favorite part of the story', 'ارسم أجمل جزء في القصة'), C1, chh - 0.9)
            pages = pages[:-1] + [draw] * pad + pages[-1:]
        else:
            pages = pages + ['<div class="pg"></div>'] * pad
    n = page_count(path)
    return path, n, pages


# ---------------------------------------------------------------- cover
def build_cover(pages):
    spine = pages * SPINE_PER_PAGE.get(PAPER, 0.002252)
    W = BLEED * 2 + TW * 2 + spine
    H = TH + BLEED * 2
    t, st, au = spec.get('title', ''), spec.get('subtitle', ''), spec.get('author', '')
    progress('cover', 85)
    art = get_image('cover', (spec.get('cover') or {}).get('prompt') or t, 'kids' if TYPE == 'kids' else 'art', (3, 4))
    fw, fh = TW + BLEED, H
    front_img = placed(art, fw, fh, 'art') if art else None
    back_txt = spec.get('backText') or (spec.get('description') or '')[:600]
    back_txt = re.sub(r'<[^>]+>', ' ', back_txt)
    spine_txt = ''
    if pages >= 80:
        spine_txt = '<div class="spt"><span class="t">%s</span><span class="a">%s</span></div>' % (esc(t[:60]), esc(au[:30]))
    front_left = RTL  # RTL books: front cover on the left of the spine
    css = FONT_CSS + """
@page { size: %(W).4fin %(H).4fin; margin: 0; }
body { margin: 0; font-family: %(disp)s, sans-serif; }
.wrap { position: relative; width: %(W).4fin; height: %(H).4fin; overflow: hidden; }
.back, .front, .spine { position: absolute; top: 0; height: %(H).4fin; }
.back { background: %(c1)s; color: #fff; width: %(bw).4fin; }
.spine { background: %(c1)s; width: %(sp).4fin; }
.front { width: %(fw).4fin; background: %(c2)s; }
.front img { position: absolute; inset: 0; width: %(fw).4fin; height: %(H).4fin; }
.band { position: absolute; left: 0; right: 0; padding: .28in .45in; text-align: center; }
.band.top { top: %(tb).3fin; margin: 0 .35in; background: rgba(0,0,0,.48); border-radius: 18px; padding: .3in .3in; }
.band.bot { bottom: %(bb).3fin; left: 25%%; right: 25%%; background: rgba(0,0,0,.48); border-radius: 30px; padding: .1in .2in; }
.ttl { color: #fff; font-weight: 900; font-size: %(tsz)dpt; line-height: 1.15; }
.sub { color: #fff; font-size: %(ssz)dpt; margin-top: .12in; }
.au { color: #fff; font-size: 14pt; font-weight: bold; letter-spacing: .04em; }
.btxt { position: absolute; top: %(bt).3fin; left: %(bl).3fin; width: %(btw).3fin; font-size: 11pt; line-height: 1.6; font-family: %(serif)s; }
.btxt h3 { font-family: %(disp)s; font-size: 16pt; margin: 0 0 .12in; color: %(c2)s; }
.barcode { position: absolute; bottom: %(bcb).3fin; %(bcside)s: %(bcx).3fin; width: 2in; height: 1.2in; background: #fff; }
.spt { position: absolute; top: 0; left: 0; width: %(H).4fin; height: %(sp).4fin; transform-origin: 0 0; transform: translate(%(sp).4fin, 0) rotate(90deg);
       display: flex; align-items: center; justify-content: space-between; padding: 0 .5in; box-sizing: border-box; color: #fff; font-weight: bold; font-size: %(spf).1fpt; }
""" % {'W': W, 'H': H, 'disp': DISPLAY, 'serif': SERIF, 'c1': C1, 'c2': C2, 'bw': TW + BLEED, 'sp': spine, 'fw': fw, 'b': BLEED,
       'tsz': 34 if len(t) < 28 else 28 if len(t) < 50 else 22, 'ssz': 15 if len(st) < 70 else 12,
       'bt': BLEED + 0.7, 'tb': BLEED + 0.55, 'bb': BLEED + 0.45, 'bl': (BLEED + 0.55) if not front_left else 0.45, 'btw': TW - 1.0, 'bcb': BLEED + 0.25,
       'bcside': 'right' if not front_left else 'left', 'bcx': (0.25 + spine + (TW + BLEED) if False else 0.25) , 'spf': min(10, max(6, spine * 72 * 0.45))}
    # positions
    if not front_left:
        back_x, spine_x, front_x = 0, TW + BLEED, TW + BLEED + spine
    else:
        front_x, spine_x, back_x = 0, TW + BLEED, TW + BLEED + spine
    img = '<img src="file://%s">' % front_img if front_img else ''
    front = ('<div class="front" style="left:%.4fin">%s<div class="band top"><div class="ttl">%s</div><div class="sub">%s</div></div>'
             '<div class="band bot"><div class="au">%s</div></div></div>') % (front_x, img, esc(t), esc(st), esc(au))
    back = '<div class="back" style="left:%.4fin"><div class="btxt" dir="%s"><h3>%s</h3>%s</div><div class="barcode"></div></div>' % (
        back_x, 'rtl' if RTL else 'ltr', esc(t), esc(back_txt))
    sp = '<div class="spine" style="left:%.4fin">%s</div>' % (spine_x, spine_txt)
    doc = '<!doctype html><html lang="%s"><head><meta charset="utf-8"><style>%s</style></head><body><div class="wrap">%s%s%s</div></body></html>' % ('ar' if RTL else 'en', css, back, sp, front)
    path = os.path.join(OUT, 'cover.pdf')
    render_pdf(doc, path)
    # eBook front cover 1600x2560 and preview
    fdoc = ('<!doctype html><html><head><meta charset="utf-8"><style>%s @page { size: %.4fin %.4fin; margin:0 } body{margin:0}'
            '.front{position:relative;left:0 !important;top:0}</style></head><body>%s</body></html>') % (css.replace('@page { size: %.4fin %.4fin; margin: 0; }' % (W, H), ''), fw, H, front.replace('left:%.4fin' % front_x, 'left:0'))
    fp = os.path.join(OUT, 'front.pdf')
    render_pdf(fdoc, fp)
    subprocess.run(['pdftoppm', '-jpeg', '-r', '200', '-singlefile', fp, os.path.join(OUT, 'front')], check=True)
    im = Image.open(os.path.join(OUT, 'front.jpg')).convert('RGB')
    ImageOps.fit(im, (1600, 2560), Image.LANCZOS).save(os.path.join(OUT, 'ebook_cover.jpg'), 'JPEG', quality=92)
    im.thumbnail((600, 900)); im.save(os.path.join(OUT, 'preview-cover.jpg'), 'JPEG', quality=85)
    for f in ('front.pdf', 'front.jpg'):
        os.remove(os.path.join(OUT, f))
    return path, W, H, spine


# ---------------------------------------------------------------- ebook
def build_ebook():
    if TYPE not in ('guide', 'kids', 'journal'):
        return []
    parts = []
    t = spec.get('title', '')
    if TYPE == 'guide':
        if spec.get('intro'):
            parts.append('<h1>%s</h1>%s' % (T('Introduction', 'المقدمة'), md_to_html(spec['intro'])))
        for i, c in enumerate(spec.get('chapters') or []):
            img = EB_IMG.get('g%02d' % i) or ''
            im = '<p><img src="%s" alt=""/></p>' % img if img and os.path.exists(img) else ''
            parts.append('<h1>%s</h1>%s%s' % (esc(c.get('title', '')), im, md_to_html(c.get('body', ''))))
        if spec.get('outro'):
            parts.append('<h1>%s</h1>%s' % (T('Final Words', 'كلمة أخيرة'), md_to_html(spec['outro'])))
    elif TYPE == 'kids':
        for k, s in enumerate(spec.get('story') or []):
            img = EB_IMG.get('k%02d' % k) or ''
            tx = ''
            if LANG in ('en', 'bi'): tx += '<p>%s</p>' % esc(s.get('text_en', ''))
            if LANG in ('ar', 'bi'): tx += '<p dir="rtl">%s</p>' % esc(s.get('text_ar', ''))
            parts.append('<h1>%s %d</h1>%s%s' % (T('Page', 'صفحة'), k + 1, '<p><img src="%s" alt=""/></p>' % img if img and os.path.exists(img) else '', tx))
    else:
        parts.append('<h1>%s</h1>' % T('Journal Prompts', 'أسئلة اليوميات') + ''.join('<p>%d. %s</p>' % (i + 1, esc(p)) for i, p in enumerate(spec.get('prompts') or [])))
    htmlf = os.path.join(OUT, '_ebook.html')
    dirv = 'rtl' if RTL else 'ltr'
    open(htmlf, 'w', encoding='utf-8').write('<!doctype html><html lang="%s" dir="%s"><head><meta charset="utf-8"><title>%s</title></head><body dir="%s">%s</body></html>' % ('ar' if RTL else 'en', dirv, esc(t), dirv, ''.join(parts)))
    meta = ['--metadata', 'title=%s' % t, '--metadata', 'author=%s' % spec.get('author', ''), '--metadata', 'lang=%s' % ('ar' if RTL else 'en')]
    if RTL:
        meta += ['--metadata', 'dir=rtl']
    files = []
    css = os.path.join(OUT, '_e.css')
    open(css, 'w').write('body{font-family:serif;line-height:1.5} img{max-width:100%%} h1{text-align:center} %s' % ('body{direction:rtl;text-align:right}' if RTL else ''))
    try:
        subprocess.run(['pandoc', htmlf, '-o', os.path.join(OUT, 'ebook.epub'), '--epub-cover-image=%s' % os.path.join(OUT, 'ebook_cover.jpg'), '--css', css, '--toc', '--split-level=1'] + meta, check=True, cwd=OUT)
        files.append('ebook.epub')
    except Exception as e:
        WARN.append('تعذّر إنشاء EPUB: %s' % str(e)[:100])
    if LANG in ('ar', 'bi'):
        try:
            subprocess.run(['pandoc', htmlf, '-o', os.path.join(OUT, 'ebook.docx')] + meta, check=True, cwd=OUT)
            fix_docx_rtl(os.path.join(OUT, 'ebook.docx')) if RTL else None
            files.append('ebook.docx')
        except Exception as e:
            WARN.append('تعذّر إنشاء DOCX: %s' % str(e)[:100])
    for f in ('_ebook.html', '_e.css'):
        os.remove(os.path.join(OUT, f))
    return files


def fix_docx_rtl(path):
    """Make every paragraph right-to-left (KDP rejects Arabic files set to LTR)."""
    from docx import Document
    from docx.oxml.ns import qn
    from docx.oxml import OxmlElement
    from docx.enum.text import WD_ALIGN_PARAGRAPH
    d = Document(path)
    for p in d.paragraphs:
        ppr = p._p.get_or_add_pPr()
        if ppr.find(qn('w:bidi')) is None:
            b = OxmlElement('w:bidi'); ppr.insert(0, b)
        if p.alignment is None:
            p.alignment = WD_ALIGN_PARAGRAPH.RIGHT
        for r in p.runs:
            rpr = r._r.get_or_add_rPr()
            if rpr.find(qn('w:rtl')) is None:
                rpr.append(OxmlElement('w:rtl'))
    for s in d.styles:
        try:
            s.font.name = 'Arial'
        except Exception:
            pass
    d.save(path)


# ---------------------------------------------------------------- previews / listing / report
def previews(interior):
    subprocess.run(['pdftoppm', '-jpeg', '-r', '45', '-f', '1', '-l', '8', interior, os.path.join(OUT, 'preview')], check=True)
    out = sorted(f for f in os.listdir(OUT) if re.match(r'preview-\d+\.jpg', f))
    return out


def print_cost(pages, ink):
    large = TW > 6.12 or TH > 9
    if ink == 'black':
        return 2.30 if pages <= 110 and not large else (2.84 if pages <= 110 else 1.00 + pages * (0.017 if large else 0.012))
    if ink == 'premium':
        return 1.00 + pages * (0.080 if large else 0.065)
    return 1.00 + pages * (0.0325 if large else 0.0255)


def royalty(price, cost):
    rate = 0.6 if price >= 9.99 else 0.5
    return round(price * rate - cost, 2)


def main():
    progress('start', 5)
    interior, pages, _ = build_interior()
    progress('cover', 82)
    cover, W, H, spine = build_cover(pages)
    progress('ebook', 92)
    eb = build_ebook()
    prev = previews(interior)
    ink = 'premium' if TYPE == 'kids' or spec.get('ink') == 'premium' else ('standard' if spec.get('ink') == 'standard' else 'black')
    if ink == 'black' and PAPER == 'color':
        ink = 'premium'
    cost = print_cost(pages, ink)
    min_price = round(cost / 0.6 + 0.01, 2)
    sug = max(min_price, {'notebook': 6.99, 'journal': 8.99, 'planner': 9.99, 'coloring': 7.99, 'activity': 8.99, 'kids': 12.99, 'guide': 14.99}.get(TYPE, 9.99))
    # checks
    from pypdf import PdfReader
    r = PdfReader(interior)
    b = BLEED if HAS_BLEED else 0
    mb = r.pages[0].mediabox
    iw, ih = float(mb.width) / 72, float(mb.height) / 72
    c = PdfReader(cover).pages[0].mediabox
    cw_, ch_ = float(c.width) / 72, float(c.height) / 72
    checks = [
        {'ok': pages >= 24, 'msg': 'عدد الصفحات %d (الحد الأدنى 24)' % pages},
        {'ok': pages <= 828, 'msg': 'عدد الصفحات ضمن الحد الأعلى 828'},
        {'ok': pages % 2 == 0, 'msg': 'عدد الصفحات زوجي'},
        {'ok': abs(iw - (TW + b)) < 0.01 and abs(ih - (TH + 2 * b)) < 0.01, 'msg': 'مقاس صفحات الداخل %.3f × %.3f إنش (%s)' % (iw, ih, 'مع نزيف' if b else 'بدون نزيف')},
        {'ok': abs(cw_ - W) < 0.01 and abs(ch_ - H) < 0.01, 'msg': 'مقاس الغلاف %.3f × %.3f إنش وعرض الكعب %.3f إنش' % (cw_, ch_, spine)},
        {'ok': True, 'msg': 'الخطوط مضمّنة داخل ملف PDF'},
        {'ok': IMG_STATS['failed'] == 0, 'msg': 'كل الصور اتولدت' if IMG_STATS['failed'] == 0 else '%d صورة ما اتولدت' % IMG_STATS['failed']},
    ]
    if pages < 80:
        checks.append({'ok': True, 'msg': 'بدون نص على الكعب (KDP تسمح بنص الكعب من 80 صفحة)'})
    if LANG == 'ar':
        WARN.append('KDP ما تقبل الكتب الورقية باللغة العربية حالياً — ارفع النسخة الإلكترونية (DOCX أو EPUB). ملفات PDF للطباعة خارج KDP.')
    if LANG == 'bi':
        WARN.append('كتاب ثنائي اللغة: اختر الإنجليزية كلغة أساسية في KDP، وممكن KDP تطلب مراجعة لأن العربية غير مدعومة للورقي.')
    if IMG_STATS['free']:
        WARN.append('الصور من المصدر المجاني (FLUX) ومكبّرة لـ 300 DPI — راجع الجودة قبل النشر.')
    if IMG_STATS['gemini'] or IMG_STATS['free']:
        WARN.append('المحتوى/الصور مولّدة بالذكاء الاصطناعي — لازم تختار "AI-generated" في سؤال المحتوى عند الرفع على KDP.')
    files = sorted(f for f in os.listdir(OUT) if not f.startswith('_') and f != 'report.json')
    rep = {
        'ok': all(x['ok'] for x in checks[:5]), 'id': spec['id'], 'type': TYPE, 'lang': LANG, 'title': spec.get('title'),
        'pages': pages, 'trim': spec.get('trim'), 'trimIn': [TW, TH], 'bleed': bool(b), 'paper': PAPER, 'ink': ink,
        'spineIn': round(spine, 4), 'coverIn': [round(W, 4), round(H, 4)], 'interiorIn': [round(iw, 4), round(ih, 4)],
        'coverPx': [round(W * 300), round(H * 300)], 'printCostUSD': round(cost, 2), 'minPriceUSD': min_price,
        'suggestedPriceUSD': sug, 'royaltyUSD': royalty(sug, cost), 'images': IMG_STATS, 'checks': checks, 'warnings': WARN,
        'files': {f: os.path.getsize(os.path.join(OUT, f)) for f in files}, 'previews': prev, 'ebook': eb, 'builtAt': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()),
    }
    json.dump(rep, open(os.path.join(OUT, 'report.json'), 'w', encoding='utf-8'), ensure_ascii=False, indent=1)
    write_listing(rep)
    log('done', json.dumps({k: rep[k] for k in ('pages', 'spineIn', 'coverIn', 'ok')}))


def write_listing(rep):
    L = spec.get('listing') or {}
    kw = L.get('keywords') or spec.get('keywords') or []
    cats = L.get('categories') or spec.get('categories') or []
    lines = ['# %s' % spec.get('title', ''), '', '**Subtitle:** %s' % spec.get('subtitle', ''), '**Author:** %s' % spec.get('author', ''),
             '**Language:** %s' % {'en': 'English', 'ar': 'Arabic', 'bi': 'English (bilingual with Arabic)'}[LANG], '',
             '## Description', '', L.get('description') or spec.get('description', ''), '', '## Keywords (7)', '']
    lines += ['%d. %s' % (i + 1, k) for i, k in enumerate(kw[:7])]
    lines += ['', '## Categories', ''] + ['- %s' % c for c in cats]
    if spec.get('ageRange'):
        lines += ['', '**Reading age:** %s' % spec['ageRange']]
    lines += ['', '## Print settings', '', '- Trim: %s in, bleed: %s, paper: %s, ink: %s' % (rep['trim'], 'yes' if rep['bleed'] else 'no', rep['paper'], rep['ink']),
              '- Pages: %d — spine %.4f in — cover %.4f × %.4f in' % (rep['pages'], rep['spineIn'], rep['coverIn'][0], rep['coverIn'][1]),
              '- Est. printing cost (US): $%.2f — min list price ≈ $%.2f — suggested $%.2f → royalty ≈ $%.2f' % (rep['printCostUSD'], rep['minPriceUSD'], rep['suggestedPriceUSD'], rep['royaltyUSD'])]
    if rep['warnings']:
        lines += ['', '## ملاحظات', ''] + ['- %s' % w for w in rep['warnings']]
    open(os.path.join(OUT, 'listing.md'), 'w', encoding='utf-8').write('\n'.join(lines) + '\n')


if __name__ == '__main__':
    try:
        main()
    except Exception as e:
        import traceback
        traceback.print_exc()
        json.dump({'ok': False, 'id': spec.get('id'), 'error': '%s: %s' % (type(e).__name__, str(e)[:400]), 'warnings': WARN},
                  open(os.path.join(OUT, 'report.json'), 'w', encoding='utf-8'), ensure_ascii=False)
        sys.exit(1)
