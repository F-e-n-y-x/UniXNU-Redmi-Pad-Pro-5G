// Host self-check of orient.h and keymap.h (build.sh runs it): cc -O2 orient-test.c -lm && ./a.out
#include <assert.h>
#include <stdio.h>
#include "orient.h"
#include "keymap.h"

static double deg(double d) { return d * M_PI / 180; }
// Gravity for the tablet turned `a` degrees (sector convention of orient.h), tilted `tilt` degrees up from flat.
static int sec(double a, double tilt, int cur) {
  return orient_sector(sin(deg(a)) * sin(deg(tilt)), -cos(deg(a)) * sin(deg(tilt)), -cos(deg(tilt)), cur);
}

int main(void) {
  assert(sec(0, 90, 0) == 0 && sec(90, 90, 0) == 90 && sec(180, 90, 0) == 180 && sec(270, 90, 0) == 270);
  assert(sec(60, 90, 0) == 0);        // inside 45 + 20
  assert(sec(70, 90, 0) == 90);       // past it
  assert(sec(30, 90, 90) == 90);      // hysteresis holds 90 down to 25
  assert(sec(20, 90, 90) == 0);
  assert(sec(340, 90, 0) == 0 && sec(290, 90, 0) == 270);
  assert(sec(90, 20, 0) == -1);       // near flat: ignored
  assert(sec(90, 40, 0) == 90);
  assert(orient_sector(0, 0, 0, 0) == -1);

  orient_state s = {0, -1, 0};
  assert(orient_step(&s, 1, 0, 0, 0.0, 1.0) == -1);    // candidate 90 starts
  assert(orient_step(&s, 1, 0, 0, 0.5, 1.0) == -1);    // held 0.5 s
  assert(orient_step(&s, 0, 0, -1, 0.7, 1.0) == -1);   // laid flat: candidate dropped
  assert(orient_step(&s, 1, 0, 0, 0.8, 1.0) == -1);    // starts over
  assert(orient_step(&s, 1, 0, 0, 1.9, 1.0) == 90 && s.current == 90);
  assert(orient_step(&s, 1, 0, 0, 5.0, 1.0) == -1);    // already there
  assert(orient_step(&s, 0, 1, 0, 6.0, 0.5) == -1 && orient_step(&s, 0, 1, 0, 6.5, 0.5) == 180);
  int sh;   // keymap.h against HIToolbox Events.h
  assert(ansi_code('a', &sh) == 0x00 && !sh && ansi_code('b', &sh) == 0x0B && ansi_code('Q', &sh) == 0x0C && sh);
  assert(ansi_code('5', &sh) == 0x17 && ansi_code('6', &sh) == 0x16 && ansi_code('0', &sh) == 0x1D && !sh);
  assert(ansi_code('%', &sh) == 0x17 && sh && ansi_code('"', &sh) == 0x27 && sh && ansi_code('?', &sh) == 0x2C && sh);
  assert(ansi_code('`', &sh) == 0x32 && !sh && ansi_code('~', &sh) == 0x32 && sh && ansi_code('\\', &sh) == 0x2A);
  assert(ansi_code('.', &sh) == 0x2F && ansi_code('l', &sh) == 0x25 && ansi_code(' ', &sh) == 0x31 && ansi_code(0xe9, &sh) == -1);
  assert(ansi_code(1, &sh) == -1 && ansi_code(0, &sh) == -1);
  assert(ansi_shifted('q') == 'Q' && ansi_shifted('/') == '?' && ansi_shifted('\'') == '"' && ansi_shifted('!') == '!');
  puts("orient-test: ok");
  return 0;
}
