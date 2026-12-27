# Lo que comparten la conversión y las medidas: la red, sin la transformada, y cómo se le da el sonido.
import sys, numpy as np, torch, torch.nn as nn, torch.nn.functional as F
sys.path.insert(0, 'TIGER')
SR, WIN, HOP, LENGTH, FRAMES = 44100, 2048, 512, 529200, 1034
KINDS = ['gente', 'musica', 'ruidos']

# Con números fijos, no calculados al trazar: si no, la conversión los guarda mal.
def pool(x, output_size):   # igual que adaptive_avg_pool1d
    n, m = int(x.shape[-1]), int(output_size)
    if n == m: return x
    w = np.zeros((n, m), 'f4')
    for i in range(m):
        a, b = i * n // m, -((-(i + 1) * n) // m); w[a:b, i] = 1 / (b - a)
    return torch.matmul(x, torch.from_numpy(w))
def stretch(x, size, mode):   # igual que interpolate con «nearest»
    n = int(x.shape[-1]); size = int(size)
    if n == size: return x
    return torch.index_select(x, -1, torch.from_numpy(np.arange(size, dtype='i4') * n // size))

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
# El bloque que se repite 8 veces con los mismos pesos: basta con convertirlo una. Va en dos mitades porque entero se convierte mal.
class Across(nn.Module):
    """Mira cada instante a lo largo de las 57 bandas."""
    def __init__(self, net): super().__init__(); self.path = net.separator.freq_path
    def forward(self, x):
        y = self.path[0](x.permute(0, 3, 1, 2).reshape(FRAMES, 132, 57)).reshape(1, FRAMES, 132, 57).permute(0, 2, 1, 3)
        return self.path[2](self.path[1](y)).permute(0, 1, 3, 2) + x
class Along(nn.Module):
    """Mira cada banda a lo largo del tiempo."""
    def __init__(self, net): super().__init__(); self.path = net.separator.frame_path
    def forward(self, z):
        y = self.path[0](z.permute(0, 2, 1, 3).reshape(57, 132, FRAMES)).reshape(1, 57, 132, FRAMES).permute(0, 2, 1, 3)
        return self.path[2](self.path[1](y)) + z
class Join(nn.Module):
    """Prepara la vuelta siguiente."""
    def __init__(self, net): super().__init__(); self.join = net.separator.concat_block
    def forward(self, y, start): return self.join(start + y)
class Back(nn.Module):
    """Bandas a la máscara compleja de cada tipo [3, 2, 1025, 1034], en el orden de KINDS."""
    def __init__(self, net): super().__init__(); self.mask, self.widths, self.n = net.mask, [int(w) for w in net.band_width], net.num_output
    def forward(self, y):
        parts = []
        for i, w in enumerate(self.widths):
            o = self.mask[i](y[:, :, i]).reshape(4, self.n, w, FRAMES); m = o[0:2] * torch.sigmoid(o[2:4]); total = m.sum(1)
            re = m[0] - ((total[0] - 1) / self.n).unsqueeze(0); im = m[1] - (total[1] / self.n).unsqueeze(0)
            parts.append(torch.stack([torch.stack([re[k], im[k]]) for k in (2, 0, 1)]))
        return torch.cat(parts, 2)
def pieces(whole):
    return {kind: (Front(net).eval(), Across(net).eval(), Along(net).eval(), Join(net).eval(), Back(net).eval()) for kind, net in (('gente', whole.dialog), ('musica', whole.music), ('ruidos', whole.effect))}
def chain(front, across, along, join, back, spec):
    x = start = front(spec)
    for _ in range(8): y = along(across(x)); x = join(y, start)
    return back(y)
def packaged(folder, unit):
    """Los modelos de Core ML, encadenados como en la app. Da [3 redes, 3 tipos, 2, 1025, 1034]."""
    import coremltools as ct
    nets = [[ct.models.MLModel(f'{folder}/{kind}-{part}.mlpackage', compute_units=unit) for part in ('front', 'across', 'along', 'join', 'back')] for kind in KINDS]
    def run(f, a, b, j, e, spec):
        return chain(lambda s: f.predict({'mix': s})['x'], lambda x: a.predict({'x': x})['z'], lambda z: b.predict({'z': z})['y'], lambda y, s: j.predict({'y': y, 'start': s})['next'], lambda y: e.predict({'y': y})['mask'], spec)
    return lambda spec: np.stack([run(*net, spec) for net in nets])
def ratio(m): p = abs(m) ** 2; return p / (p.sum(0) + 1e-9)
# Qué hacer con las 3 redes, cada una entrenada para un tipo pero capaz de dar los tres.
RECIPES = {'tres-directo': lambda m: m[range(3), range(3)], 'tres-reparto': lambda m: ratio(m[range(3), range(3)]),
           'red-gente': lambda m: ratio(m[0]), 'red-musica': lambda m: ratio(m[1]), 'red-ruidos': lambda m: ratio(m[2]), 'media': lambda m: ratio(m.mean(0))}
window = torch.hann_window(WIN)
def spectrum(x): return torch.stft(torch.as_tensor(x, dtype=torch.float32), WIN, HOP, window=window, return_complex=True)
def sound(S, n): return torch.istft(S, WIN, HOP, window=window, length=n).numpy()
def sort(x, masks, step=8):
    """Reparte `x` (mono, 44,1 kHz) con cada receta: {receta: [gente, musica, ruidos]}."""
    hop = step * SR; fade = LENGTH - hop; n = len(x); pad = np.concatenate([np.zeros(fade), x, np.zeros(LENGTH)])
    ramp = np.sin(np.linspace(0, np.pi / 2, fade)) ** 2; w = np.ones(LENGTH); w[:fade] = ramp; w[-fade:] = 1 - ramp
    out = {r: np.zeros((3, len(pad))) for r in RECIPES}
    for at in range(0, n + fade, hop):
        part = pad[at:at + LENGTH]; level = np.sqrt(np.mean(part ** 2))
        if level < 1e-6: continue
        S = spectrum(part); m = np.asarray(masks(torch.view_as_real(S / level * .1).permute(2, 0, 1)[None].contiguous().numpy()), dtype='f4')
        m = m[:, :, 0] + 1j * m[:, :, 1]
        for r, recipe in RECIPES.items(): out[r][:, at:at + LENGTH] += sound(S * torch.from_numpy(recipe(m).astype('c8')), LENGTH) * w
    return {r: o[:, fade:fade + n] for r, o in out.items()}
