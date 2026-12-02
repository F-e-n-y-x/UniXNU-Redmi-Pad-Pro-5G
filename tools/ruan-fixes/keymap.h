// US ANSI virtual key code for an ASCII character (HIToolbox kVK_ANSI_*), and whether it needs Shift. -1 if none.
// Plain C so orient-test.c checks it on the host. The index in kANSI is the key code (10 is the ISO key, unused).
#pragma once
#include <string.h>

static const char kANSI[] = "asdfhgzxcv\x01" "bqweryt123465=97-80]ou[ip\rlj'k;\\,/nm.\t `";
static const char kShifted[] = "~!@#$%^&*()_+{}|:\"<>?", kUnshifted[] = "`1234567890-=[]\\;',./";

static int ansi_code(unsigned c, int *shift) {
  *shift = 0;
  if (c >= 'A' && c <= 'Z') c += 'a' - 'A', *shift = 1;
  const char *s = c > 1 && c < 128 ? strchr(kShifted, (int)c) : NULL;
  if (s) c = (unsigned char)kUnshifted[s - kShifted], *shift = 1;
  const char *k = c > 1 && c < 128 ? strchr(kANSI, (int)c) : NULL;
  return k ? (int)(k - kANSI) : -1;
}

// The character Shift gives on a US keyboard (letters upper-cased), or c itself.
static unsigned ansi_shifted(unsigned c) {
  if (c >= 'a' && c <= 'z') return c - ('a' - 'A');
  const char *s = c > 1 && c < 128 ? strchr(kUnshifted, (int)c) : NULL;
  return s ? (unsigned char)kShifted[s - kUnshifted] : c;
}
