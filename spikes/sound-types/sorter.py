# Lo que comparten la conversión y las medidas: la red, sin la transformada, y cómo se le da el sonido.
import sys, numpy as np, torch, torch.nn as nn, torch.nn.functional as F
sys.path.insert(0, 'TIGER')
SR, WIN, HOP, LENGTH, FRAMES = 44100, 2048, 512, 529200, 1034
KINDS = ['gente', 'musica', 'ruidos']

def pool(x, output_size):   # igual que adaptive_avg_pool1d, con pesos fijos
    n, m = x.shape[-1], output_size
    if n == m: return x
    w = torch.zeros(n, m)
    for i in range(m):
        a, b = i * n // m, -((-(i + 1) * n) // m); w[a:b, i] = 1 / (b - a)
    return torch.matmul(x, w)
def stretch(x, size, mode):
    n = x.shape[-1]
    if n == size: return x
    return x[..., torch.arange(size) * n // size]

def network():
    # Sus paquetes cargan también lo de entrenar: aquí solo hacen falta tres archivos.
    import importlib, types
    for name in ('look2hear', 'look2hear.models', 'look2hear.layers'):
        sys.modules[name] = types.ModuleType(name); sys.modules[name].__path__ = ['TIGER/' + name.replace('.', '/')]
    for name in ('activations', 'normalizations'): setattr(sys.modules['look2hear.layers'], name, importlib.import_module('look2hear.layers.' + name))
    t = importlib.import_module('look2hear.models.tiger_dnr')
    class Functional:
        def __getattr__(self, name): return {'adaptive_avg_pool1d': pool, 'interpolate': stretch}.get(name) or getattr(F, name)
    t.F = Functional()
    return t.TIGERDNR.from_pretrained('JusperLee/TIGER-DnR', revision='b7a59560bbca10febbcd46fb01600f868e587f57').eval()

class Front(nn.Module):
    """Espectro [1, 2, 1025, 1034] a 57 bandas [1, 132, 57, 1034]."""
    def __init__(self, net): super().__init__(); self.BN, self.widths = net.BN, [int(w) for w in net.band_width]
    def forward(self, spec):
        at, bands = 0, []
        for norm, w in zip(self.BN, self.widths): bands.append(norm(spec[:, :, at:at + w].reshape(1, 2 * w, FRAMES))); at += w
        return torch.stack(bands, 2)
class Block(nn.Module):
    """El bloque que se repite 8 veces con los mismos pesos: en la conversión basta con una."""
    def __init__(self, net): super().__init__(); self.deep = net.separator
    def forward(self, x, start):
        y = self.deep.freq_time_process(x, 1, 57, 132, FRAMES); return y, self.deep.concat_block(start + y)
class Back(nn.Module):
    """Bandas a la máscara compleja del tipo `k` [1, 2, 1025, 1034]."""
    def __init__(self, net, k): super().__init__(); self.mask, self.widths, self.k, self.n = net.mask, [int(w) for w in net.band_width], k, net.num_output
    def forward(self, y):
        parts = []
        for i, w in enumerate(self.widths):
            o = self.mask[i](y[:, :, i]).reshape(4, self.n, w, FRAMES); m = o[0:2] * torch.sigmoid(o[2:4]); total = m.sum(1)
            parts.append(torch.stack([m[0, self.k] - (total[0] - 1) / self.n, m[1, self.k] - total[1] / self.n]))
        return torch.cat(parts, 1).unsqueeze(0)
def pieces(whole):
    return {kind: (Front(net).eval(), Block(net).eval(), Back(net, k).eval())
            for kind, net, k in (('gente', whole.dialog, 2), ('musica', whole.music, 0), ('ruidos', whole.effect, 1))}
def chain(front, block, back, spec):
    x = start = front(spec)
    for _ in range(8): y, x = block(x, start)
    return back(y)
def packaged(folder, unit):
    """Los nueve modelos de Core ML, encadenados como en la app."""
    import coremltools as ct
    nets = [[ct.models.MLModel(f'{folder}/{kind}-{part}.mlpackage', compute_units=unit) for part in ('front', 'block', 'back')] for kind in KINDS]
    def masks(spec):
        return np.concatenate([chain(lambda s: f.predict({'mix': s})['x'], lambda x, s: (lambda r: (r['y'], r['next']))(b.predict({'x': x, 'start': s})),
                                     lambda y: e.predict({'y': y})['mask'], spec) for f, b, e in nets], 1)
    return masks
window = torch.hann_window(WIN)
def spectrum(x): return torch.stft(torch.as_tensor(x, dtype=torch.float32), WIN, HOP, window=window, return_complex=True)
def sound(S, n): return torch.istft(S, WIN, HOP, window=window, length=n).numpy()
def sort(x, masks, ratio, step=8):
    """Reparte `x` (mono, 44,1 kHz). `ratio`: usar la salida solo como proporción, para que las partes sumen el total."""
    hop = step * SR; fade = LENGTH - hop; n = len(x); pad = np.concatenate([np.zeros(fade), x, np.zeros(LENGTH)])
    ramp = np.sin(np.linspace(0, np.pi / 2, fade)) ** 2; w = np.ones(LENGTH); w[:fade] = ramp; w[-fade:] = 1 - ramp
    out = np.zeros((3, len(pad)))
    for at in range(0, n + fade, hop):
        part = pad[at:at + LENGTH]; level = np.sqrt(np.mean(part ** 2))
        if level < 1e-6: continue
        S = spectrum(part); m = np.asarray(masks(torch.view_as_real(S / level * .1).permute(2, 0, 1)[None].contiguous().numpy()), dtype='f4')[0]
        m = torch.from_numpy(m[0::2] + 1j * m[1::2]).to(torch.complex64)
        if ratio: p = m.abs() ** 2; m = (p / (p.sum(0) + 1e-9)).to(torch.complex64)
        out[:, at:at + LENGTH] += sound(S * m, LENGTH) * w
    return out[:, fade:fade + n]
