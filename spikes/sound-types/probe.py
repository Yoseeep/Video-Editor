# Prueba desechable: dónde pone la red cada sonido por separado y mezclado. python probe.py <escenas> <modelos>
import sys, numpy as np, soundfile as sf, soxr, coremltools as ct
from sorter import *
folder, path = sys.argv[1:]; KINDS_ = KINDS; n = LENGTH
parts = ('front', 'across', 'along', 'join', 'back'); f, a, b, j, e = [ct.models.MLModel(f'{path}/gente-{p}.mlpackage', compute_units=ct.ComputeUnit.CPU_ONLY) for p in parts]
masks = lambda s: chain(lambda s: f.predict({'mix': s})['x'], lambda x: a.predict({'x': x})['z'], lambda z: b.predict({'z': z})['y'], lambda y, s: j.predict({'y': y, 'start': s})['next'], lambda y: e.predict({'y': y})['mask'], s)
def load(p, at=8):
    x, s = sf.read(p, always_2d=True); x = soxr.resample(x.mean(1), s, SR)[at * SR:at * SR + n]; return x / np.sqrt(np.mean(x ** 2))
echo, crowd, noise, near = [load(f'{folder}/bar-{k}.wav') for k in ('musica', 'gente', 'ruidos', 'A')]; dry = load('m.ogg', 20)
half = dry * .85 + echo * .5
cases = {'música seca': [dry], 'música con eco': [echo], 'murmullo': [crowd], 'una voz cercana': [near], 'risas y vasos': [noise],
         'música seca y murmullo': [dry, crowd], 'música con eco y murmullo': [echo, crowd], 'música con eco 10 dB más alta que el murmullo': [echo * 3.16, crowd],
         'música con algo de eco y murmullo': [half, crowd], 'música con eco y una voz': [echo, near], 'música seca, murmullo, risas y vasos': [dry, crowd, noise]}
db = lambda x: 10 * np.log10(np.mean(x ** 2) + 1e-12)
for name, src in cases.items():
    x = sum(src); S = spectrum(x / np.sqrt(np.mean(x ** 2)) * .1); m = np.asarray(masks(torch.view_as_real(S).permute(2, 0, 1)[None].contiguous().numpy()), dtype='f4'); m = m[:, :, 0] + 1j * m[:, :, 1]
    out = abs(S.numpy() * ratio(m)) ** 2; share = 100 * out.sum((1, 2)) / out.sum()
    line = ', '.join(f'{k} {v:.0f} %' for k, v in zip(KINDS, share)); detail = ''
    if len(src) > 1:
        E = np.array([abs(spectrum(s).numpy()) ** 2 for s in src]); W = E / E.sum(0)
        detail = ' | ' + ' / '.join('[' + ' '.join(f'{100 * o[w > .8].sum() / out[:, w > .8].sum():.0f}' for o in out) + ']' for w in W)
    print(f'CASO dB {name}: {line}{detail}', flush=True)
