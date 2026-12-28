"""Pasa HTDemucs a Core ML para «Mejorar la música». Lo usa .github/workflows/music-model.yml, en un Mac.

    python musica.py <sonido> <salida>

Solo convierte el centro de la red; la transformada y la normalización las hace la app (MusicExtractor).
Entran el espectro [1, 4, 2048, 336] y la onda [1, 2, 343980]; salen iguales, con la suma de batería, bajo y otros.
Termina con error si el resultado no coincide con la red original, para que no se publique.
"""
import math
import os
import subprocess
import sys
import time

import coremltools as ct
import numpy as np

SAMPLES, RATE = 343_980, 44_100
# Error máximo frente a la red original, en dB. A 16 bits, muy por debajo de lo que se oye.
LIMIT = -40


def difference(got, want):
    return 10 * np.log10(np.mean((got - want) ** 2) / np.mean(want ** 2) + 1e-20)


def predict(path, unit):
    """En un proceso aparte, por si Core ML se cierra al cargar."""
    data = dict(np.load('entrada.npz'))
    model = ct.models.MLModel(path, compute_units=ct.ComputeUnit[unit])
    model.predict(data)
    start = time.time()
    result = model.predict(data)
    print(f'{time.time() - start:.1f} s por 7,8 s', flush=True)
    np.savez('salida.npz', **result)


def convert(sound, out):
    import soundfile
    import soxr
    import torch
    import torch.nn as nn
    import torch.nn.functional as F
    from demucs.pretrained import get_model

    core = get_model('htdemucs').models[0].eval()

    def attention(self, query, key, value, need_weights=False, attn_mask=None, key_padding_mask=None, **_):
        """La misma cuenta que la de PyTorch, escrita con operaciones que Core ML admite."""
        heads, size = self.num_heads, self.embed_dim
        parts = [F.linear(x, self.in_proj_weight[i * size:(i + 1) * size], self.in_proj_bias[i * size:(i + 1) * size])
                 for i, x in enumerate((query, key, value))]
        q, k, v = [x.reshape(1, int(x.shape[1]), heads, size // heads).permute(0, 2, 1, 3) for x in parts]
        y = torch.softmax(q @ k.transpose(-1, -2) / math.sqrt(size // heads), -1) @ v
        return self.out_proj(y.permute(0, 2, 1, 3).reshape(1, -1, size)), None

    class Music(nn.Module):
        def __init__(self, net):
            super().__init__()
            self.net = net

        def forward(self, x, xt):
            n, skips, wave_skips, lengths, wave_lengths = self.net, [], [], [], []
            for i, encode in enumerate(n.encoder):
                lengths.append(int(x.shape[-1]))
                wave_lengths.append(int(xt.shape[-1]))
                xt = n.tencoder[i](xt)
                wave_skips.append(xt)
                x = encode(x, None)
                if i == 0:
                    x = x + n.freq_emb_scale * n.freq_emb.weight.t()[None, :, :, None]
                skips.append(x)
            channels, bins = int(x.shape[1]), int(x.shape[2])
            x = n.channel_upsampler(x.reshape(1, channels, -1)).reshape(1, n.bottom_channels, bins, -1)
            x, xt = n.crosstransformer(x, n.channel_upsampler_t(xt))
            x = n.channel_downsampler(x.reshape(1, n.bottom_channels, -1)).reshape(1, channels, bins, -1)
            xt = n.channel_downsampler_t(xt)
            for i, decode in enumerate(n.decoder):
                x, _ = decode(x, skips.pop(), lengths.pop())
                xt, _ = n.tdecoder[i](xt, wave_skips.pop(), wave_lengths.pop())
            # Batería, bajo y otros. La cuarta es la voz.
            return x.reshape(4, 4, 2048, 336)[:3].sum(0, keepdim=True), xt.reshape(4, 2, SAMPLES)[:3].sum(0, keepdim=True)

    samples, rate = soundfile.read(sound, always_2d=True)
    mono = soxr.resample(samples.mean(1), rate, RATE)[4 * RATE:][:SAMPLES]
    wave = torch.from_numpy(np.stack([mono, mono]).astype('f4'))[None]
    with torch.inference_mode():
        want = core(wave)[0, :3].sum(0)
        spectrum = core._spec(wave)
        magnitude = core._magnitude(spectrum)
        mean, std, wave_mean, wave_std = magnitude.mean(), magnitude.std(), wave.mean(), wave.std()
        x, xt = (magnitude - mean) / (1e-5 + std), (wave - wave_mean) / (1e-5 + wave_std)
        nn.MultiheadAttention.forward = attention
        net = Music(core).eval()
        y, yt = net(x, xt)

        def error_of(y, yt):
            """Cuánto se aparta lo que se oye de lo que da la red original, en dB."""
            got = core._ispec(core._mask(spectrum, (y * std + 3 * mean)[None]), SAMPLES)[0, 0] + yt[0] * wave_std + 3 * wave_mean
            return difference(got.numpy(), want.numpy())

        error = error_of(y, yt)
        print(f'El centro de la red, frente a la original: {error:.0f} dB', flush=True)
        if not error < 2 * LIMIT:
            sys.exit('No coincide con la red original')
        np.savez('entrada.npz', x=x.numpy(), xt=xt.numpy())
        traced = torch.jit.trace(net, (x, xt), check_trace=False)

    os.makedirs(out, exist_ok=True)
    heavy = {'conv', 'conv_transpose', 'linear', 'matmul'}
    variants = {
        'todo16': ct.precision.FLOAT16,
        'pesos16': ct.transform.FP16ComputePrecision(op_selector=lambda op: op.op_type in heavy),
        'sin-norma': ct.transform.FP16ComputePrecision(op_selector=lambda op: op.op_type not in {'softmax', 'reduce_mean', 'reduce_sum', 'reduce_sum_square', 'layer_norm', 'instance_norm', 'batch_norm', 'real_div', 'sqrt', 'rsqrt', 'square'}),
        'conv16': ct.transform.FP16ComputePrecision(op_selector=lambda op: op.op_type in {'conv', 'conv_transpose'}),
        'lineal16': ct.transform.FP16ComputePrecision(op_selector=lambda op: op.op_type in {'linear', 'matmul'}),
    }
    for name, precision in variants.items():
        model = ct.convert(
            traced,
            inputs=[ct.TensorType('x', shape=x.shape, dtype=np.float32), ct.TensorType('xt', shape=xt.shape, dtype=np.float32)],
            outputs=[ct.TensorType('spec', dtype=np.float32), ct.TensorType('wave', dtype=np.float32)],
            minimum_deployment_target=ct.target.macOS15, compute_precision=precision, skip_model_load=True)
        path = f'{out}/{name}.mlpackage'
        model.save(path)
        size = sum(os.path.getsize(os.path.join(d, f)) for d, _, files in os.walk(path) for f in files) / 1e6
        for unit in ('CPU_ONLY', 'ALL'):
            if subprocess.run([sys.executable, __file__, 'predecir', path, unit]).returncode:
                print('MEDIDA', name, unit, 'se cierra', flush=True); continue
            got = {key: torch.from_numpy(value) for key, value in np.load('salida.npz').items()}
            print('MEDIDA', name, unit, f"{size:.0f} MB, espectro {difference(got['spec'].numpy(), y.numpy()):.0f} dB, lo que se oye {error_of(got['spec'], got['wave']):.0f} dB", flush=True)
    sys.exit('Solo es una medida')


if __name__ == '__main__':
    predict(*sys.argv[2:]) if sys.argv[1] == 'predecir' else convert(*sys.argv[1:])
