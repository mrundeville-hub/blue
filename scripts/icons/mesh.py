# b.png -> b.npz: the b blown up like a balloon. z^2 = 2u, where u solves the Poisson equation inside the letter, so there are no creases.
# Units: thousandths of an em from the letter's lower left. Run by draw.py.
import numpy as np
from PIL import Image
from scipy import ndimage as nd, sparse as sp
from scipy.sparse.linalg import spsolve
from skimage import measure
s, pad = 2.0, 60; m = np.asarray(Image.open('b.png').convert('L'), float)[::-1] / 255   # row 0 is the bottom
h = 2.5; f = int(h * s); m = m[:m.shape[0] // f * f, :m.shape[1] // f * f]
sd0 = nd.distance_transform_edt(m > .5) - nd.distance_transform_edt(m <= .5)
sd0 = (nd.gaussian_filter(sd0, 4) / s).reshape(m.shape[0] // f, f, -1, f).mean((1, 3))
Y, X = np.mgrid[0:sd0.shape[0], 0:sd0.shape[1]] * h + h / 2 - pad
def inflate(sd, out, k):
    ins = sd > 0; idx = -np.ones(sd.shape, int); idx[ins] = np.arange(ins.sum()); n = ins.sum(); ys, xs = np.nonzero(ins)
    R, C, V = [], [], []; diag = np.zeros(n)
    for dy, dx in ((0,1),(0,-1),(1,0),(-1,0)):
        ny, nx = ys + dy, xs + dx; q = idx[ny, nx]; a = q >= 0; R.append(np.nonzero(a)[0]); C.append(q[a]); V.append(-np.ones(a.sum())); diag[a] += 1
        t = np.clip(sd[ys, xs] / (sd[ys, xs] - sd[ny, nx] + 1e-9), .08, 1); diag[~a] += 1 / t[~a]
    A = sp.csc_matrix((np.concatenate(V + [diag]), (np.concatenate(R + [np.arange(n)]), np.concatenate(C + [np.arange(n)]))), (n, n))
    U = np.minimum(sd, 0) * 30.0; U[ins] = spsolve(A, np.full(n, h * h)); U = nd.gaussian_filter(U, .9)
    # flatter than a tube: the height saturates, so wide strokes keep a broad calm top for reflections
    top = np.sqrt(2 * U.max()) * k; zs = np.arange(-top - 3 * h, top + 3 * h, h)
    v, fc, _, _ = measure.marching_cubes((2 * U * k * k)[:, :, None] - zs[None, None] ** 2, 0)
    P = np.stack([v[:, 1] * h + h / 2 - pad, v[:, 0] * h + h / 2 - pad, zs[0] + v[:, 2] * h], 1); np.savez(out, v=P.astype('f4'), f=fc.astype('i4')); print(out, len(P), 2 * top, P.min(0), P.max(0))
inflate(sd0 + 7, 'b.npz', .95)
