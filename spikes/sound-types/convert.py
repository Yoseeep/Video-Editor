# Prueba desechable. python convert.py <escena.wav> <carpeta de salida>
import sys, time, os, numpy as np, torch, soundfile as sf, soxr, coremltools as ct
from sorter import *
whole = network(); nets = pieces(whole)
x, s = sf.read(sys.argv[1]); x = soxr.resample(x, s, SR)[4 * SR:4 * SR + LENGTH]; out = sys.argv[2]
snr = lambda a, b: 10 * np.log10(np.mean((a - b) ** 2) / np.mean(b ** 2))
S = spectrum(x / np.sqrt(np.mean(x ** 2)) * .1); spec = torch.view_as_real(S).permute(2, 0, 1)[None].contiguous(); want, given = [], []
# Las normalizaciones usan números tan pequeños que en 16 bits se quedan en cero.
NORMS = {'reduce_mean', 'reduce_sum', 'reduce_sum_square', 'sub', 'square', 'sqrt', 'rsqrt', 'real_div', 'add', 'mul', 'pow', 'layer_norm', 'instance_norm', 'softmax'}
MIXED = ct.transform.FP16ComputePrecision(op_selector=lambda op: op.op_type not in NORMS)
F16, F32 = ct.precision.FLOAT16, ct.precision.FLOAT32
def check(kind):
    for name, unit in (('block32', ct.ComputeUnit.CPU_ONLY), ('block16', ct.ComputeUnit.CPU_AND_GPU), ('block16', ct.ComputeUnit.CPU_ONLY)):
        try:
            load = lambda n: ct.models.MLModel(f'{out}/{kind}-{n}.mlpackage', compute_units=unit); (a, y, following, mask), (ga, gy) = want[-1], given[-1]
            b = load(name); given_x = {'x': ga.numpy(), 'start': ga.numpy()}; r = b.predict(given_x); t = time.time(); b.predict(given_x); t = time.time() - t
            print(name, unit.name, 'diferencia: bloque %.0f y %.0f dB;' % (snr(r['y'], y), snr(r['next'], following)), round(t, 2), 's por bloque', flush=True)
        except Exception as e: print(name, unit.name, 'FALLA', str(e)[:300], flush=True)
def probe(block, x):
    """Si algo falla, saber qué pieza de la red se convierte mal. Para antes de seguir."""
    bad, deep = False, block.deep
    across = x.permute(0, 3, 1, 2).reshape(FRAMES, 132, 57); along = x.permute(0, 2, 1, 3).reshape(57, 132, FRAMES); turned = x.permute(0, 1, 3, 2).contiguous()
    pieces = [('bandas, convoluciones', deep.freq_path[0], across), ('bandas, atención', deep.freq_path[1], turned), ('bandas, norma', deep.freq_path[2], turned),
              ('tiempo, convoluciones', deep.frame_path[0], along), ('tiempo, atención', deep.frame_path[1], x), ('tiempo, norma', deep.frame_path[2], x), ('mezcla', deep.concat_block, x)]
    for name, net, given in pieces:
        try:
            net = net.eval(); given = given.contiguous(); expected = net(given).numpy()
            m = ct.convert(torch.jit.trace(net, given, check_trace=False), inputs=[ct.TensorType('x', shape=given.shape)], outputs=[ct.TensorType('y')], minimum_deployment_target=ct.target.macOS15,
                           compute_precision=F32, compute_units=ct.ComputeUnit.CPU_ONLY)
            t = time.time(); d = snr(m.predict({'x': given.numpy()})['y'], expected); bad |= d > -40; print('PIEZA dB', name, '%.0f' % d, round(time.time() - t, 2), 's', flush=True)
        except Exception as e: bad = True; print('PIEZA dB', name, 'FALLA', str(e)[:300], flush=True)
    if bad: sys.exit('hay piezas mal convertidas')
with torch.inference_mode():
    for kind, (front, block, back) in nets.items():
        t = time.time(); a = front(spec); y, following = block(a, a); mask = back(y); print(kind, 'PyTorch, un bloque de 8:', round(time.time() - t, 1), 's', flush=True)
        want.append([a.numpy(), y.numpy(), following.numpy(), mask.numpy()]); given.append([a, y])
        if kind == 'gente': probe(block, a)
        for part, net, inputs, outputs, precision in (('front', front, {'mix': spec}, ['x'], F32), ('block32', block, {'x': a, 'start': a}, ['y', 'next'], F32), ('block16', block, {'x': a, 'start': a}, ['y', 'next'], MIXED), ('back', back, {'y': y}, ['mask'], F16)):
            t = time.time(); traced = torch.jit.trace(net, tuple(inputs.values()), check_trace=False)
            m = ct.convert(traced, inputs=[ct.TensorType(n, shape=v.shape) for n, v in inputs.items()], outputs=[ct.TensorType(n) for n in outputs],
                           minimum_deployment_target=ct.target.macOS15, compute_precision=precision, skip_model_load=True)
            m.save(f'{out}/{kind}-{part}.mlpackage'); print(kind, part, 'convertido en', round(time.time() - t), 's', flush=True)
        if kind == 'gente': check(kind)
for name in ('block32', 'block16'): print(name, 'peso', round(sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(f'{out}/musica-{name}.mlpackage') for f in fs) / 1e6, 1), 'MB', flush=True)
