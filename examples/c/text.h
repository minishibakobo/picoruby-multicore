#ifndef TEXT_H
#define TEXT_H
#include <stdbool.h>
#include <stdint.h>

int32_t text_sum_to(int32_t n);
int32_t text_words(const char *text);
const char *text_upper(const char *text);
double text_mean(double a, double b);
bool text_blank(const char *text);
int32_t text_seen(void);
int32_t text_scan(void);
int32_t text_scans(void);

#endif
