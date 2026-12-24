// Pemakaian: ./kmeans data.csv K hasil.csv [naif|shared]
#include <cuda_runtime.h>
#include <cstdio>
#include <cstdlib>
#include <cfloat>
#include <string>
#include <vector>
#include <fstream>
#include <chrono>
using namespace std;

#define CK(x) do { cudaError_t e = (x); if (e != cudaSuccess) { \
    fprintf(stderr, "CUDA error: %s (baris %d)\n", cudaGetErrorString(e), __LINE__); exit(1); } } while (0)

const int TPB = 256, MAXIT = 100, STOP_DIV = 10000, MAXK = 32;

__host__ __device__ inline int terdekat(float x, float y, const float* cx, const float* cy, int K, float& best) {
    int bk = 0; best = FLT_MAX;
    for (int k = 0; k < K; k++) {
        float dx = x - cx[k], dy = y - cy[k], d = dx * dx + dy * dy;
        if (d < best) { best = d; bk = k; }
    }
    return bk;
}

__global__ void assign_kernel(const float* x, const float* y, int n, const float* cx, const float* cy,
                              int K, int* label, float* dist, int* changed) {
    int i = blockIdx.x * blockDim.x + threadIdx.x;
    if (i >= n) return;
    float best; int bk = terdekat(x[i], y[i], cx, cy, K, best);
    if (label[i] != bk) { label[i] = bk; atomicAdd(changed, 1); }
    dist[i] = best;
}

// Versi naif: semua thread berebut alamat global yang sama
__global__ void acc_naif(const float* x, const float* y, const float* dist, int n, int K, const int* label,
                         double* sx, double* sy, int* cnt, double* sse) {
    int i = blockIdx.x * blockDim.x + threadIdx.x;
    if (i >= n) return;
    int k = label[i];
    atomicAdd(&sx[k], (double)x[i]);
    atomicAdd(&sy[k], (double)y[i]);
    atomicAdd(&cnt[k], 1);
    atomicAdd(sse, (double)dist[i]);
}

__inline__ __device__ double warpReduceSum(double val) {
    for (int offset = 16; offset > 0; offset >>= 1)
        val += __shfl_down_sync(0xffffffff, val, offset);
    return val;
}

__inline__ __device__ int warpReduceSumInt(int val) {
    for (int offset = 16; offset > 0; offset >>= 1)
        val += __shfl_down_sync(0xffffffff, val, offset);
    return val;
}

// Versi shared (dioptimasi): reduksi per warp via shuffle + shared memory,
// menghindari bottleneck atomicAdd(double) di shared memory pada GPU sm_75.
// Hanya 1 thread per kluster per blok yang melakukan atomicAdd ke global memory.
__global__ void acc_shared(const float* x, const float* y, const float* dist, int n, int K, const int* label,
                           double* sx, double* sy, int* cnt, double* sse) {
    const int WARPS = TPB / 32;
    __shared__ double wsx[WARPS][MAXK], wsy[WARPS][MAXK], wsse[WARPS];
    __shared__ int wcnt[WARPS][MAXK];

    int t = threadIdx.x, i = blockIdx.x * blockDim.x + t;
    int lane = t & 31, wid = t >> 5;

    bool valid = (i < n);
    int myk = valid ? label[i] : -1;
    double myx = valid ? (double)x[i] : 0.0;
    double myy = valid ? (double)y[i] : 0.0;
    double myd = valid ? (double)dist[i] : 0.0;

    // Reduksi SSE per warp lalu simpan ke shared memory
    double sd = warpReduceSum(myd);
    if (lane == 0) wsse[wid] = sd;

    // Reduksi koordinat dan jumlah titik tiap kluster per warp
    for (int k = 0; k < K; k++) {
        int m = (myk == k) ? 1 : 0;
        double rx = warpReduceSum(m ? myx : 0.0);
        double ry = warpReduceSum(m ? myy : 0.0);
        int rc = warpReduceSumInt(m);
        if (lane == 0) { wsx[wid][k] = rx; wsy[wid][k] = ry; wcnt[wid][k] = rc; }
    }
    __syncthreads();

    // Gabungkan hasil antar warp di shared memory lalu 1 atomicAdd per kluster ke global memory
    if (t < K) {
        double bx = 0.0, by = 0.0; int bc = 0;
        for (int w = 0; w < WARPS; w++) { bx += wsx[w][t]; by += wsy[w][t]; bc += wcnt[w][t]; }
        if (bc) {
            atomicAdd(&sx[t], bx);
            atomicAdd(&sy[t], by);
            atomicAdd(&cnt[t], bc);
        }
    }
    if (t == 0) {
        double bsse = 0.0;
        for (int w = 0; w < WARPS; w++) bsse += wsse[w];
        atomicAdd(sse, bsse);
    }
}

double kmeansCPU(const vector<float>& x, const vector<float>& y, int K,
                 vector<float> cx, vector<float> cy, int& iters) {
    int n = x.size(); vector<int> label(n, -1); double sse = 0; iters = 0;
    while (iters < MAXIT) {
        iters++;
        vector<double> sx(K, 0), sy(K, 0); vector<int> cnt(K, 0);
        int changed = 0; sse = 0;
        for (int i = 0; i < n; i++) {
            float best; int k = terdekat(x[i], y[i], cx.data(), cy.data(), K, best);
            if (label[i] != k) { label[i] = k; changed++; }
            sse += best; sx[k] += x[i]; sy[k] += y[i]; cnt[k]++;
        }
        for (int k = 0; k < K; k++)
            if (cnt[k]) { cx[k] = sx[k] / cnt[k]; cy[k] = sy[k] / cnt[k]; }
        if ((long long)changed * STOP_DIV <= n) break;
    }
    return sse;
}

template <class T> T* gmalloc(size_t n) { T* p; CK(cudaMalloc(&p, n * sizeof(T))); return p; }

int main(int argc, char** argv) {
    if (argc < 4) { printf("Pemakaian: %s data.csv K hasil.csv [naif|shared]\n", argv[0]); return 1; }
    int K = atoi(argv[2]);
    bool shared = !(argc > 4 && string(argv[4]) == "naif");

    ifstream f(argv[1]);
    if (!f) { fprintf(stderr, "Tidak bisa membuka %s\n", argv[1]); return 1; }
    string line; getline(f, line);
    vector<float> hx, hy; float a, b;
    while (getline(f, line)) if (sscanf(line.c_str(), "%f,%f", &a, &b) == 2) { hx.push_back(a); hy.push_back(b); }
    int n = hx.size();
    if (K < 1 || K > MAXK || K > n) { fprintf(stderr, "K tidak valid (n = %d)\n", n); return 1; }
    printf("Titik: %d, K = %d, mode = %s\n", n, K, shared ? "shared" : "naif");

    vector<float> cx0(K), cy0(K);
    for (int k = 0; k < K; k++) { long long j = (long long)k * n / K; cx0[k] = hx[j]; cy0[k] = hy[j]; }

    CK(cudaFree(gmalloc<int>(1)));   // inisialisasi CUDA di luar pengukuran waktu
    auto g0 = chrono::steady_clock::now();
    float *x = gmalloc<float>(n), *y = gmalloc<float>(n), *dist = gmalloc<float>(n);
    float *cx = gmalloc<float>(K), *cy = gmalloc<float>(K);
    int *label = gmalloc<int>(n), *changed = gmalloc<int>(1), *cnt = gmalloc<int>(K);
    double *sx = gmalloc<double>(K), *sy = gmalloc<double>(K), *sse = gmalloc<double>(1);
    CK(cudaMemcpy(x, hx.data(), n * sizeof(float), cudaMemcpyHostToDevice));
    CK(cudaMemcpy(y, hy.data(), n * sizeof(float), cudaMemcpyHostToDevice));
    CK(cudaMemset(label, 0xFF, n * sizeof(int)));

    vector<float> gx = cx0, gy = cy0;
    vector<double> hsx(K), hsy(K); vector<int> hc(K);
    int B = (n + TPB - 1) / TPB, iters = 0, hch = 0; double hsse = 0;
    while (iters < MAXIT) {
        iters++;
        CK(cudaMemcpy(cx, gx.data(), K * sizeof(float), cudaMemcpyHostToDevice));
        CK(cudaMemcpy(cy, gy.data(), K * sizeof(float), cudaMemcpyHostToDevice));
        CK(cudaMemset(changed, 0, sizeof(int)));
        CK(cudaMemset(sse, 0, sizeof(double)));
        CK(cudaMemset(sx, 0, K * sizeof(double)));
        CK(cudaMemset(sy, 0, K * sizeof(double)));
        CK(cudaMemset(cnt, 0, K * sizeof(int)));
        assign_kernel<<<B, TPB>>>(x, y, n, cx, cy, K, label, dist, changed);
        if (shared) acc_shared<<<B, TPB>>>(x, y, dist, n, K, label, sx, sy, cnt, sse);
        else        acc_naif<<<B, TPB>>>(x, y, dist, n, K, label, sx, sy, cnt, sse);
        CK(cudaGetLastError());
        CK(cudaMemcpy(&hch, changed, sizeof(int), cudaMemcpyDeviceToHost));
        CK(cudaMemcpy(&hsse, sse, sizeof(double), cudaMemcpyDeviceToHost));
        CK(cudaMemcpy(hsx.data(), sx, K * sizeof(double), cudaMemcpyDeviceToHost));
        CK(cudaMemcpy(hsy.data(), sy, K * sizeof(double), cudaMemcpyDeviceToHost));
        CK(cudaMemcpy(hc.data(), cnt, K * sizeof(int), cudaMemcpyDeviceToHost));
        for (int k = 0; k < K; k++)
            if (hc[k]) { gx[k] = hsx[k] / hc[k]; gy[k] = hsy[k] / hc[k]; }
        printf("iterasi %2d | berpindah = %8d | SSE = %.4f\n", iters, hch, hsse);
        if ((long long)hch * STOP_DIV <= n) break;
    }
    double gms = chrono::duration<double, milli>(chrono::steady_clock::now() - g0).count();

    int ci; auto c0 = chrono::steady_clock::now();
    double csse = kmeansCPU(hx, hy, K, cx0, cy0, ci);
    double cms = chrono::duration<double, milli>(chrono::steady_clock::now() - c0).count();

    for (int k = 0; k < K; k++) printf("kluster %d: %.4f, %.4f (%d titik)\n", k, gx[k], gy[k], hc[k]);
    printf("GPU: %d iterasi, %.2f ms, SSE = %.4f\n", iters, gms, hsse);
    printf("CPU: %d iterasi, %.2f ms, SSE = %.4f\nSpeedup: %.2fx\n", ci, cms, csse, cms / gms);

    vector<int> hl(n);
    CK(cudaMemcpy(hl.data(), label, n * sizeof(int), cudaMemcpyDeviceToHost));
    FILE* o = fopen(argv[3], "w");
    fprintf(o, "lat,lon,cluster\n");
    for (int i = 0; i < n; i++) fprintf(o, "%.6f,%.6f,%d\n", hx[i], hy[i], hl[i]);
    fclose(o);
    return 0;
}
