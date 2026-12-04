/* SPDX-License-Identifier: LGPL-2.1-or-later */
#include <windows.h>
#include <fcntl.h>
#include <io.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "blockinput.h"
#include "udfread.h"

#define MAX_EXTENTS 128
#define MAX_READ_BLOCKS 128
#define MAX_DIRECTORY_ENTRIES 512
#define MAX_MEMBER_SIZE (UINT64_C(64) << 30)

struct input {
    udfread_block_input api;
    uint32_t blocks;
    unsigned requests;
    int io_failed;
};

struct extent {
    uint64_t start;
    uint64_t length;
};

static int put_be(uint64_t value, unsigned bytes)
{
    for (unsigned i = bytes; i > 0; --i) {
        if (putchar((int)((value >> ((i - 1) * 8)) & 255)) == EOF) return 0;
    }
    return 1;
}

static uint32_t image_size(udfread_block_input *api)
{
    return ((struct input *)api)->blocks;
}

/* R + LBA:u32 + block count:u32 on stdout; exactly count * 2048 bytes on stdin. */
static int read_blocks(udfread_block_input *api, uint32_t lba, void *buf, uint32_t count, int flags)
{
    struct input *input = (struct input *)api;
    uint8_t *out = buf;
    (void)flags;
    if (input->io_failed || count == 0 || lba >= input->blocks || count > input->blocks - lba || count > 4096) return -1;
    for (uint32_t at = 0; at < count;) {
        uint32_t n = count - at > MAX_READ_BLOCKS ? MAX_READ_BLOCKS : count - at;
        if (++input->requests > 4096) return -1;
        if (putchar('R') == EOF || !put_be(lba + at, 4) || !put_be(n, 4) || fflush(stdout)
                || fread(out + (size_t)at * UDF_BLOCK_SIZE, UDF_BLOCK_SIZE, n, stdin) != n) {
            input->io_failed = 1;
            return -1;
        }
        at += n;
    }
    return (int)count;
}

static UDFFILE *open_member(udfread *disc)
{
    UDFDIR *dir = udfread_opendir(disc, "/BDMV/STREAM");
    if (!dir) return NULL;
    UDFFILE *file = NULL;
    struct udfread_dirent entry;
    unsigned count = 0;
    int unique = 1;
    while (udfread_readdir(dir, &entry)) {
        if (++count > MAX_DIRECTORY_ENTRIES) { unique = 0; break; }
        const char *ext = strrchr(entry.d_name, '.');
        if (entry.d_type != UDF_DT_REG || !ext || _stricmp(ext, ".m2ts")) continue;
        if (file) { unique = 0; break; }
        file = udfread_file_openat(dir, entry.d_name);
        if (!file) { unique = 0; break; }
    }
    udfread_closedir(dir);
    if (!unique && file) { udfread_file_close(file); return NULL; }
    return file;
}

static unsigned map_member(UDFFILE *file, const struct input *input, struct extent *extents, uint64_t *size)
{
    int64_t length = udfread_file_size(file);
    uint8_t prefix[4096];
    if (length < sizeof(prefix) || (uint64_t)length > MAX_MEMBER_SIZE
            || (uint64_t)length > (uint64_t)input->blocks * UDF_BLOCK_SIZE
            || udfread_file_read(file, prefix, sizeof(prefix)) != sizeof(prefix)) return 0;
    for (size_t at = 4; at < sizeof(prefix); at += 192) if (prefix[at] != 0x47) return 0;
    uint32_t blocks = (uint32_t)(((uint64_t)length + UDF_BLOCK_SIZE - 1) / UDF_BLOCK_SIZE);
    uint32_t previous = 0;
    unsigned count = 0;
    ULONGLONG deadline = GetTickCount64() + 5000;
    for (uint32_t i = 0; i < blocks; ++i) {
        if ((i & 4095) == 0 && GetTickCount64() > deadline) return 0;
        uint32_t physical = udfread_file_lba(file, i);
        if (physical == 0 || physical >= input->blocks) return 0;
        if (i == 0 || physical != previous + 1) {
            if (count == MAX_EXTENTS) return 0;
            extents[count++] = (struct extent){(uint64_t)physical * UDF_BLOCK_SIZE, 0};
        }
        extents[count - 1].length += UDF_BLOCK_SIZE;
        previous = physical;
    }
    extents[count - 1].length -= (uint64_t)blocks * UDF_BLOCK_SIZE - (uint64_t)length;
    *size = (uint64_t)length;
    return count;
}

int main(int argc, char **argv)
{
    if (argc != 2 || !argv[1][0] || strspn(argv[1], "0123456789") != strlen(argv[1])) return 2;
    unsigned long long blocks = strtoull(argv[1], NULL, 10);
    if (blocks == 0 || blocks > UINT32_MAX || _setmode(_fileno(stdin), _O_BINARY) == -1
            || _setmode(_fileno(stdout), _O_BINARY) == -1) return 2;
    struct input input = {{NULL, read_blocks, image_size}, (uint32_t)blocks, 0, 0};
    struct extent extents[MAX_EXTENTS];
    uint64_t size = 0;
    unsigned count = 0;
    udfread *disc = udfread_init();
    if (!disc) return 1;
    if (udfread_open_input(disc, &input.api) == 0) {
        UDFFILE *file = open_member(disc);
        if (file) {
            count = map_member(file, &input, extents, &size);
            udfread_file_close(file);
        }
    }
    udfread_close(disc);
    if (input.io_failed) return 1;
    if (!count) return putchar('N') == EOF || fflush(stdout) ? 1 : 0;
    if (putchar('M') == EOF || !put_be(size, 8) || !put_be(count, 4)) return 1;
    for (unsigned i = 0; i < count; ++i) {
        if (!put_be(extents[i].start, 8) || !put_be(extents[i].length, 8)) return 1;
    }
    return fflush(stdout) ? 1 : 0;
}