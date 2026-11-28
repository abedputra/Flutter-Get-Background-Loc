/// Minimal dense-matrix helpers for the small (<= 4x4) EKF matrices.
typedef Mat = List<List<double>>;

/// An r x c matrix of zeros.
Mat zeros(int r, int c) => List.generate(r, (_) => List.filled(c, 0.0));

/// The n x n identity matrix.
Mat identity(int n) => List.generate(n, (i) => List.generate(n, (j) => i == j ? 1.0 : 0.0));

/// The transpose of [a].
Mat transpose(Mat a) => List.generate(a[0].length, (i) => List.generate(a.length, (j) => a[j][i]));

/// The matrix product a * b.
Mat matMul(Mat a, Mat b) {
  final n = a.length, m = b[0].length, k = b.length;
  final out = zeros(n, m);
  for (var i = 0; i < n; i++) {
    for (var j = 0; j < m; j++) {
      var s = 0.0;
      for (var t = 0; t < k; t++) {
        s += a[i][t] * b[t][j];
      }
      out[i][j] = s;
    }
  }
  return out;
}

/// The element-wise sum a + b.
Mat matAdd(Mat a, Mat b) =>
    List.generate(a.length, (i) => List.generate(a[0].length, (j) => a[i][j] + b[i][j]));

/// The element-wise difference a - b.
Mat matSub(Mat a, Mat b) =>
    List.generate(a.length, (i) => List.generate(a[0].length, (j) => a[i][j] - b[i][j]));

/// The matrix-vector product a * v.
List<double> matVec(Mat a, List<double> v) => List.generate(a.length, (i) {
  var s = 0.0;
  for (var j = 0; j < v.length; j++) {
    s += a[i][j] * v[j];
  }
  return s;
});

/// Gauss-Jordan inverse with partial pivoting. Returns null if singular.
Mat? inverse(Mat src) {
  final n = src.length;
  final a = List.generate(
    n,
    (r) => List.generate(2 * n, (c) => c < n ? src[r][c] : (c - n == r ? 1.0 : 0.0)),
  );
  for (var col = 0; col < n; col++) {
    var pivot = col;
    for (var r = col + 1; r < n; r++) {
      if (a[r][col].abs() > a[pivot][col].abs()) pivot = r;
    }
    if (a[pivot][col].abs() < 1e-12) return null;
    final tmp = a[col];
    a[col] = a[pivot];
    a[pivot] = tmp;
    final pv = a[col][col];
    for (var c = 0; c < 2 * n; c++) {
      a[col][c] /= pv;
    }
    for (var r = 0; r < n; r++) {
      if (r == col) continue;
      final f = a[r][col];
      if (f == 0) continue;
      for (var c = 0; c < 2 * n; c++) {
        a[r][c] -= f * a[col][c];
      }
    }
  }
  return List.generate(n, (r) => a[r].sublist(n));
}

/// Quadratic form v^T M v.
double quadForm(List<double> v, Mat m) {
  var s = 0.0;
  for (var i = 0; i < v.length; i++) {
    for (var j = 0; j < v.length; j++) {
      s += v[i] * m[i][j] * v[j];
    }
  }
  return s;
}
