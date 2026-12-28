#include "text.h"
#include <ctype.h>
#include <string.h>

static int32_t seen;

int32_t
text_sum_to(int32_t n)
{
  int32_t i, sum = 0;
  for (i = 1; i <= n; i++) sum = (sum + i) % 1000007;
  return sum;
}

int32_t
text_words(const char *text)
{
  int32_t words = 0;
  bool in_word = false;
  seen++;
  for (; *text; text++) {
    bool space = isspace((unsigned char)*text);
    if (!space && !in_word) words++;
    in_word = !space;
  }
  return words;
}

const char *
text_upper(const char *text)
{
  static char upper[64];
  size_t i, n = strlen(text);
  if (n >= sizeof upper) return NULL;
  for (i = 0; i <= n; i++) upper[i] = (char)toupper((unsigned char)text[i]);
  return upper;
}

double text_mean(double a, double b) { return (a + b) / 2.0; }

bool text_blank(const char *text) { return text[strspn(text, " \t\n")] == '\0'; }

int32_t text_seen(void) { return seen; }

static int32_t scans;

/* Runs as a task: again after 5 ms, and never after the tenth time (-2). */
int32_t
text_scan(void)
{
  return ++scans < 10 ? 5 : -2;
}

int32_t text_scans(void) { return scans; }
