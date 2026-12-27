# Prueba desechable. python convert.py <escena.wav> <carpeta de salida>
import sys, time, os, numpy as np, torch, soundfile as sf, soxr, coremltools as ct
from sorter import *
whole = network(); nets = pieces(whole)
x, s = sf.read(sys.argv[1]); x = soxr.resample(x, s, SR)[4 * SR:4 * SR + LENGTH]; out = sys.argv[2]
snr = lambda a, b: 10 * np.log10(np.mean((a - b) ** 2) / np.mean(b ** 2))
S = spectrum(x / np.sqrt(np.mean(x ** 2)) * .1); spec = torch.view_as_real(S).permute(2, 0, 1)[None].contiguous(); want, given = [], []
F16, F32 = ct.precision.FLOAT16, ct.precision.FLOAT32
with torch.inference_mode():
    for kind, (front, block, back) in nets.items():
        t = time.time(); a = front(spec); y, following = block(a, a); mask = back(y); print(kind, 'PyTorch, un bloque de 8:', round(time.time() - t, 1), 's', flush=True)
        want.append([a.numpy(), y.numpy(), following.numpy(), mask.numpy()]); given.append([a, y])
        for part, net, inputs, outputs, precision in (('front', front, {'mix': spec}, ['x'], F32), ('block', block, {'x': a, 'start': a}, ['y', 'next'], F16), ('back', back, {'y': y}, ['mask'], F16)):
            t = time.time(); traced = torch.jit.trace(net, tuple(inputs.values()), check_trace=False)
            m = ct.convert(traced, inputs=[ct.TensorType(n, shape=v.shape) for n, v in inputs.items()], outputs=[ct.TensorType(n) for n in outputs],
                           minimum_deployment_target=ct.target.macOS15, compute_precision=precision, skip_model_load=True)
            m.save(f'{out}/{kind}-{part}.mlpackage'); print(kind, part, 'convertido en', round(time.time() - t), 's', flush=True)
print('peso', round(sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(out) for f in fs) / 1e6, 1), 'MB', flush=True)
for unit in (ct.ComputeUnit.CPU_AND_GPU, ct.ComputeUnit.CPU_AND_NE):
    try:
        load = lambda name: ct.models.MLModel(f'{out}/{name}.mlpackage', compute_units=unit)
        for kind, (a, y, following, mask), (ga, gy) in zip(KINDS, want, given):
            f, b, e = load(kind + '-front'), load(kind + '-block'), load(kind + '-back')
            r = b.predict({'x': ga.numpy(), 'start': ga.numpy()})
            print(unit.name, kind, 'diferencia: entrada %.0f, bloque %.0f y %.0f, salida %.0f dB' % (snr(f.predict({'mix': spec.numpy()})['x'], a), snr(r['y'], y), snr(r['next'], following), snr(e.predict({'y': gy.numpy()})['mask'], mask)), flush=True)
        masks = packaged(out, unit); masks(spec.numpy()); t = time.time(); masks(spec.numpy()); print(unit.name, 'red completa:', round(time.time() - t, 2), 's por 12 s', flush=True)
    except Exception as e: print(unit.name, 'FALLA', str(e)[:300], flush=True)
