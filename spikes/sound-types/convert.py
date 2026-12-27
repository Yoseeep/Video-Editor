# Prueba desechable. python convert.py <escena.wav> <carpeta de salida>
import sys, time, os, numpy as np, torch, soundfile as sf, soxr, coremltools as ct
from sorter import *
nets = pieces(network()); out = sys.argv[2]
x, s = sf.read(sys.argv[1]); x = soxr.resample(x, s, SR)[4 * SR:4 * SR + LENGTH]
snr = lambda a, b: 10 * np.log10(np.mean((a - b) ** 2) / np.mean(b ** 2))
S = spectrum(x / np.sqrt(np.mean(x ** 2)) * .1); spec = torch.view_as_real(S).permute(2, 0, 1)[None].contiguous()
# Las normalizaciones usan números tan pequeños que en 16 bits se quedan en cero.
NORMS = {'reduce_mean', 'reduce_sum', 'reduce_sum_square', 'sub', 'square', 'sqrt', 'rsqrt', 'real_div', 'add', 'mul', 'pow', 'layer_norm', 'instance_norm', 'softmax'}
F32, F16, MIXED = ct.precision.FLOAT32, ct.precision.FLOAT16, ct.transform.FP16ComputePrecision(op_selector=lambda op: op.op_type not in NORMS)
size = lambda path: sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(path) for f in fs) / 1e6
total = 0
with torch.inference_mode():
    for kind, (front, across, along, back) in nets.items():
        a = front(spec); z = across(a); y, following = along(z, a); mask = back(y)
        for part, net, given, expected, precisions in (('front', front, {'mix': spec}, {'x': a}, (F32,)), ('across', across, {'x': a}, {'z': z}, (MIXED, F32)),
                                                       ('along', along, {'z': z, 'start': a}, {'y': y, 'next': following}, (MIXED, F32)), ('back', back, {'y': y}, {'mask': mask}, (F16, F32))):
            traced = torch.jit.trace(net, tuple(given.values()), check_trace=False); path = f'{out}/{kind}-{part}.mlpackage'
            for precision in precisions:   # la primera que salga igual que el original
                t = time.time()
                ct.convert(traced, inputs=[ct.TensorType(n, shape=v.shape) for n, v in given.items()], outputs=[ct.TensorType(n) for n in expected],
                           minimum_deployment_target=ct.target.macOS15, compute_precision=precision, skip_model_load=True).save(path)
                took = time.time() - t; model = ct.models.MLModel(path, compute_units=ct.ComputeUnit.CPU_ONLY); values = {n: v.numpy() for n, v in given.items()}
                got = model.predict(values); t = time.time(); model.predict(values); t = time.time() - t; worst = max(snr(got[n], v.numpy()) for n, v in expected.items())
                print(f'{kind} {part}: {"32" if precision is F32 else "16"} bits, {worst:.0f} dB, {size(path):.1f} MB, {t:.2f} s, convertido en {took:.0f} s', flush=True)
                if worst < -35: break
            else: sys.exit('ninguna conversión vale')
            total += size(path)
print(f'peso total {total:.1f} MB', flush=True)
