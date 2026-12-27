# Prueba desechable. Crea las escenas con cada parte por separado: python scene.py <carpeta>
import csv, glob, io, os, sys, urllib.request
import numpy as np, soundfile as sf, soxr, pyarrow.parquet as pq
from scipy.signal import fftconvolve
out = sys.argv[1]; os.makedirs(out + '/src', exist_ok=True); os.chdir(out)
SR = 48000; N = 36 * SR; rng = np.random.default_rng(3)
ESC = 'https://raw.githubusercontent.com/karolpiczak/ESC-50/master/'
def get(url, name):
    if not os.path.exists('src/' + name): urllib.request.urlretrieve(url, 'src/' + name)
    return 'src/' + name
def load(path):
    x, s = sf.read(path, dtype='float64', always_2d=True); return soxr.resample(x.mean(1), s, SR)
voices = pq.read_table(get('https://huggingface.co/datasets/google/fleurs/resolve/main/parquet-data/es_419/validation-00000-of-00001.parquet', 'es.parquet')).to_pylist()
rms = lambda x: np.sqrt(np.mean(x[abs(x) > 1e-4] ** 2) + 1e-12)
def speech(row):
    x, s = sf.read(io.BytesIO(row['audio']['bytes'])); on = np.where(abs(x) > .03 * abs(x).max())[0]
    x = soxr.resample(x[on[0]:on[-1]], s, SR); return x / rms(x)
def room(x, t60, wet, seed, direct=1):
    g = np.random.default_rng(seed); n = int(t60 * SR); h = g.standard_normal(n) * 10 ** (-3 * np.arange(n) / n)
    h[:int(.008 * SR)] = 0; h *= wet / np.sqrt((h ** 2).sum()); h[0] = direct
    return fftconvolve(x, h)[:len(x)]
def place(parts):
    o = np.zeros(N)
    for x, start in parts:
        i = int(start * SR); k = min(len(x), N - i)
        if k > 0: o[i:i + k] += x[:k]
    return o
def save(name, parts):
    for k, v in parts.items(): sf.write(f'{name}-{k}.wav', v.astype('f4'), SR, subtype='FLOAT')
    mix = sum(parts.values()); sf.write(f'{name}-mix.wav', mix.astype('f4'), SR, subtype='FLOAT')
    print(name, {k: round(10 * np.log10(np.mean(v ** 2)), 1) for k, v in parts.items()}, 'pico', round(abs(mix).max(), 2))
low = [r for r in voices if r['gender'] == 0]; high = [r for r in voices if r['gender'] == 1]
a, b = speech(low[0]), speech(high[0]); la, lb = len(a) / SR, len(b) / SR
# Dos personas que se pisan 2 s; luego vuelve la primera.
turns = [('A', 1, 1 + la), ('B', la - 1, la - 1 + lb), ('A', la + lb, la + lb + la)]
A = place([(a, turns[0][1]), (a, turns[2][1])]); B = place([(b, turns[1][1])])
open('turnos.txt', 'w').write('\n'.join(f'{p} {s:.2f} {min(e, 36):.2f}' for p, s, e in turns if s < 36))
open('frases.txt', 'w').write(low[0]['transcription'] + '\n' + high[0]['transcription'])
crowd = np.zeros(N)
for k in range(12):
    o = np.resize(np.concatenate([speech(r) for r in rng.choice(low[20:] + high[20:], 5)]), N)
    crowd += room(np.roll(o, int(rng.integers(N))), .9, 1, 10 + k, .05)
music = room(np.resize(load(get('https://raw.githubusercontent.com/librosa/data/main/audio/Kevin_MacLeod_-_Vibe_Ace.hq.ogg', 'm.ogg'))[8 * SR:], N), .8, 1, 50)
rows = list(csv.DictReader(open(get(ESC + 'meta/esc50.csv', 'esc.csv'))))
def clip(kind, n):
    return [load(get(ESC + 'audio/' + r['filename'], r['filename'])) for r in [r for r in rows if r['category'] == kind][:n]]
laughs, glasses = clip('laughing', 4), clip('glass_breaking', 3)
events = [x / rms(x) for pair in zip(laughs, glasses + [laughs[0]]) for x in pair]
noises = room(place([(x, 1.5 + 4.2 * i) for i, x in enumerate(events)]), .8, 1, 60)
save('bar', {'A': room(A, .5, .35, 1) * .1, 'B': room(B, .5, .35, 2) * .08, 'gente': crowd / rms(crowd) * .025,
             'musica': music / rms(music) * .03, 'ruidos': noises / rms(noises) * .03})
keys = np.resize(np.concatenate(clip('keyboard_typing', 3)), N); hiss = np.random.default_rng(9).standard_normal(N)
save('casa', {'A': room(A, .35, .35, 3) * .1, 'B': np.zeros(N), 'gente': np.zeros(N), 'musica': np.zeros(N),
              'ruidos': keys / rms(keys) * .012 + hiss * .0007})
