#ifndef OCR_H
#define OCR_H

/* The text in the image file `path`, one line for each line Vision finds, or NULL when it cannot be read. */
const char *ocr_text(const char *path);

#endif
