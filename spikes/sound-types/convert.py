# Convierte la red de TIGER-DnR a los tres modelos de Core ML que lleva la app. python convert.py <sonido.wav> <salida>
# El sonido solo sirve para comprobar que dan lo mismo que el original. En PyTorch 2.7 y coremltools 9, en un Mac.
import base64, os, sys, tarfile, time, numpy as np, torch, soundfile as sf, soxr, coremltools as ct
from sorter import *
net = network().dialog; out = sys.argv[2]; os.makedirs(out, exist_ok=True)
x, s = sf.read(sys.argv[1]); x = soxr.resample(x, s, SR)[4 * SR:4 * SR + LENGTH]
S = spectrum(x / np.sqrt(np.mean(x ** 2)) * .1); spec = torch.view_as_real(S).permute(2, 0, 1)[None].contiguous()
F32, F16 = ct.precision.FLOAT32, ct.precision.FLOAT16; models = {}
with torch.inference_mode():
    front, step, back = Front(net).eval(), Step(net).eval(), Back(net).eval(); one, zero = torch.ones(1), torch.zeros(1)
    start = front(spec); y = step(start, start, one); first = y
    for _ in range(7): y = step(y, start, zero)
    mask = back(y)
    for name, module, given, result, precision in (('entrada', front, {'mix': spec}, 'start', F32), ('vuelta', step, {'x': first, 'start': start, 'first': zero}, 'y', F16), ('salida', back, {'y': y}, 'masks', F16)):
        model = ct.convert(torch.jit.trace(module, tuple(given.values()), check_trace=False), inputs=[ct.TensorType(n, shape=v.shape, dtype=np.float32) for n, v in given.items()],
                           outputs=[ct.TensorType(result, dtype=np.float32)], minimum_deployment_target=ct.target.macOS15, compute_precision=precision, skip_model_load=True)
        model.author, model.license, model.short_description = 'Kai Li y otros (TIGER-DnR), convertido para Tijera', 'Apache 2.0', 'Separa voz, música y ruidos'
        path = f'{out}/tipos-{name}.mlpackage'; model.save(path)
        print(f'CASO {name}: {sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(path) for f in fs) / 1e6:.1f} MB', flush=True)
    for unit in ('CPU_ONLY', 'ALL'):
        a, b, c = [ct.models.MLModel(f'{out}/tipos-{n}.mlpackage', compute_units=ct.ComputeUnit[unit]) for n in ('entrada', 'vuelta', 'salida')]
        t = time.time(); begin = a.predict({'mix': spec.numpy()})['start']; v = begin
        for i in range(8): v = b.predict({'x': v, 'start': begin, 'first': np.float32([i == 0])})['y']
        got = torch.from_numpy(c.predict({'y': v})['masks']); took = time.time() - t
        def sounds(m): p = (m ** 2).sum(1); return torch.stack([torch.istft(S * w, WIN, HOP, window=window, length=LENGTH) for w in p / (p.sum(0) + 1e-9)])
        A, B = sounds(got), sounds(mask); print(f'CASO {unit} entero:', ' '.join(f'{k} {10 * torch.log10(((p - q) ** 2).mean() / (q ** 2).mean()):.0f} dB' for k, p, q in zip(KINDS, A, B)), f'{took:.1f} s por 12 s', flush=True)
with tarfile.open('m.tgz', 'w:gz') as t: t.add(out, 'Models')
c = base64.b64encode(open('m.tgz', 'rb').read()).decode(); print('S:SONIDO modelos')
for i in range(0, len(c), 60000): print('S:' + c[i:i + 60000])
print('S:FIN', flush=True)
