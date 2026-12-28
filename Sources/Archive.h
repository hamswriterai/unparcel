// Public libarchive functions exported by the macOS SDK's libarchive.tbd.
// Apple's SDK ships the library but omits the C headers.
#pragma once
#include <sys/types.h>
#include <stdint.h>
#include <time.h>

struct archive;
struct archive_entry;
enum { ARCHIVE_OK = 0, ARCHIVE_EOF = 1, ARCHIVE_FORMAT_RAW = 0x90000 };

struct archive *archive_read_new(void);
int archive_read_support_format_zip_seekable(struct archive *);
int archive_read_support_format_rar(struct archive *);
int archive_read_support_format_rar5(struct archive *);
int archive_read_support_format_7zip(struct archive *);
int archive_read_support_format_tar(struct archive *);
int archive_read_support_format_cpio(struct archive *);
int archive_read_support_format_cab(struct archive *);
int archive_read_support_format_lha(struct archive *);
int archive_read_support_format_xar(struct archive *);
int archive_read_support_format_raw(struct archive *);

int archive_read_support_filter_gzip(struct archive *);
int archive_read_support_filter_bzip2(struct archive *);
int archive_read_support_filter_compress(struct archive *);
int archive_read_support_filter_xz(struct archive *);
int archive_read_support_filter_lzma(struct archive *);

int archive_read_add_passphrase(struct archive *, const char *);
int archive_read_set_seek_callback(struct archive *,
    int64_t (*)(struct archive *, void *, int64_t, int));
int archive_read_open(struct archive *, void *, int (*)(struct archive *, void *),
    ssize_t (*)(struct archive *, void *, const void **), int (*)(struct archive *, void *));
int archive_read_next_header(struct archive *, struct archive_entry **);
ssize_t archive_read_data(struct archive *, void *, size_t);
int archive_read_close(struct archive *);
int archive_read_free(struct archive *);
const char *archive_error_string(struct archive *);
int archive_format(struct archive *);
int archive_filter_code(struct archive *, int);
int64_t archive_filter_bytes(struct archive *, int);

const char *archive_entry_pathname(struct archive_entry *);
const char *archive_entry_pathname_utf8(struct archive_entry *);
const char *archive_entry_symlink(struct archive_entry *);
const char *archive_entry_hardlink(struct archive_entry *);
mode_t archive_entry_filetype(struct archive_entry *);
int64_t archive_entry_size(struct archive_entry *);
time_t archive_entry_mtime(struct archive_entry *);
int archive_entry_mtime_is_set(struct archive_entry *);
