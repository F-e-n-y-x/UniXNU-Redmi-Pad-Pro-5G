// orient.h: auto-rotate decision from a gravity vector, pure C (ruan-fixes.m uses it; orient-test.c checks it on the host).
// Gravity is in the unrotated panel's coordinates: x right, y up, z out of the screen; any unit, only the direction counts.
// Held upright at rotation 0, gravity is (0, -1, 0).
#include <math.h>

typedef struct { int current, candidate; double since; } orient_state;

#define ORIENT_HYSTERESIS 20.0   // degrees past the 45-degree sector edge before a new sector counts
#define ORIENT_FLAT 0.5          // in-plane share of |g| below which the tablet lies too flat to tell (tilt < 30 degrees)

// The sector (0, 90, 180, 270) gravity points to, `current` while inside its widened sector, -1 when near flat.
static inline int orient_sector(double x, double y, double z, int current) {
  double xy = sqrt(x * x + y * y), n = sqrt(x * x + y * y + z * z);
  if (n <= 0 || xy < ORIENT_FLAT * n) return -1;
  double a = atan2(x, -y) * 180 / M_PI;
  if (a < 0) a += 360;
  if (fabs(fmod(a - current + 540, 360) - 180) <= 45 + ORIENT_HYSTERESIS) return current;
  return ((int)lround(a / 90) % 4) * 90;
}

// One sample at time t (seconds). Returns the angle to rotate to once a new sector has held for `hold` seconds, else -1.
static inline int orient_step(orient_state *s, double x, double y, double z, double t, double hold) {
  int sec = orient_sector(x, y, z, s->current);
  if (sec < 0 || sec == s->current) {
    s->candidate = -1;
    return -1;
  }
  if (sec != s->candidate) {
    s->candidate = sec;
    s->since = t;
    return -1;
  }
  if (t - s->since < hold) return -1;
  s->current = sec;
  s->candidate = -1;
  return sec;
}
