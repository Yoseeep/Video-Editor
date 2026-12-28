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
    # La vuelta también en 32 bits: ¿cuánto se pierde con 16, comparado con lo que suena en total?
    ct.convert(torch.jit.trace(step, (first, start, zero), check_trace=False), inputs=[ct.TensorType(n, shape=v.shape, dtype=np.float32) for n, v in (('x', first), ('start', start), ('first', zero))],
               outputs=[ct.TensorType('y', dtype=np.float32)], minimum_deployment_target=ct.target.macOS15, compute_precision=F32, skip_model_load=True).save('vuelta32.mlpackage')
    a, c = [ct.models.MLModel(f'{out}/tipos-{n}.mlpackage', compute_units=ct.ComputeUnit.CPU_ONLY) for n in ('entrada', 'salida')]
    def sounds(m, S): p = (m ** 2).sum(1); return torch.stack([torch.istft(S * w, WIN, HOP, window=window, length=LENGTH) for w in p / (p.sum(0) + 1e-9)])
    whole, s = sf.read(sys.argv[1]); whole = soxr.resample(whole, s, SR)
    for at in (0, 20):
        x = whole[at * SR:at * SR + LENGTH]; S = spectrum(x / np.sqrt(np.mean(x ** 2)) * .1); spec = torch.view_as_real(S).permute(2, 0, 1)[None].contiguous()
        start = front(spec); y = step(start, start, one)
        for _ in range(7): y = step(y, start, zero)
        B = sounds(back(y), S)
        for path in (f'{out}/tipos-vuelta.mlpackage', 'vuelta32.mlpackage'):
            b = ct.models.MLModel(path, compute_units=ct.ComputeUnit.CPU_ONLY); t = time.time(); v = begin = a.predict({'mix': spec.numpy()})['start']
            for i in range(8): v = b.predict({'x': v, 'start': begin, 'first': np.float32([i == 0])})['y']
            A = sounds(torch.from_numpy(c.predict({'y': v})['masks']), S); db = lambda p: float(10 * torch.log10((p ** 2).mean() + 1e-12))
            print(f'CASO {at} s, {path[-22:]}:', ' '.join(f'{k} nivel {db(q):.0f} error {db(p - q):.0f} dB;' for k, p, q in zip(KINDS, A, B)), f'{time.time() - t:.1f} s', flush=True)
