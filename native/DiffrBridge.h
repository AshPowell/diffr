#ifndef DIFFR_BRIDGE_H
#define DIFFR_BRIDGE_H
#include <stddef.h>
#include <stdint.h>

typedef struct { size_t start, end; uint32_t kind; } DiffrSpan;
typedef struct {
    size_t before_start, before_end, after_start, after_end;
    size_t before_line, after_line, before_lines, after_lines;
} DiffrHunk;
typedef struct {
    const DiffrHunk *hunks;
    size_t hunk_count;
    const DiffrSpan *before_marks, *after_marks;
    size_t before_mark_count, after_mark_count;
    const DiffrSpan *before_syntax, *after_syntax;
    size_t before_syntax_count, after_syntax_count;
    const DiffrSpan *before_folds, *after_folds;
    size_t before_fold_count, after_fold_count;
    const size_t *before_lines, *after_lines;
    size_t before_line_count, after_line_count;
    const uint64_t *before_preview, *after_preview;
    size_t modified, added, removed, similarity;
    double elapsed_ms;
    uint32_t language, coarse;
} DiffrSummary;

// The caller keeps input buffers alive for the synchronous call. Every returned
// pointer belongs to the opaque result and remains valid until diffr_free.
uint64_t diffr_new_generation(void);
void *diffr_compare(const uint8_t *before, size_t before_len,
                    const uint8_t *after, size_t after_len,
                    uint32_t flags, uint32_t detail, uint32_t language,
                    uint64_t generation);
DiffrSummary diffr_summary(const void *result);
void diffr_free(void *result);
#endif
