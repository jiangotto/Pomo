/* SPDX-License-Identifier: MIT
 * RK3506 DW-DSI HS/LP LUT sender. One mapping/configuration per session.
 * Input: panel-init-sequence records (DT,delay,len,payload...).
 * Short controls use DT=23; D,D,D,D encoded MI blocks use DT=29 with host-generated CRC16.
 * HS transport selectors are set once and restored once. MODE_CFG, clocks,
 * PHY and video timing registers are never written.
 */
#define _POSIX_C_SOURCE 200809L
#define _FILE_OFFSET_BITS 64
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <signal.h>
#include <time.h>
#ifndef DSI_LUT_TEST
#include <fcntl.h>
#include <unistd.h>
#include <sys/mman.h>
#else
#include <assert.h>
#endif

#define MODE_CFG 0x34
#define VID_MODE_CFG 0x38
#define CMD_MODE_CFG 0x68
#define GEN_HDR 0x6c
#define GEN_PLD_DATA 0x70
#define CMD_PKT_STATUS 0x74
#define GEN_WRITE_LP_BITS ((1u << 10) | (1u << 14))
#define VID_LP_CMD_EN (1u << 15)
#define FIFO_EMPTY 5u
#define FIFO_FULL 2u
#define MAX_RECORDS 4100
static volatile sig_atomic_t interrupted;
static int use_lp;
struct packet { unsigned dt, delay, length; const unsigned char *data; };
static struct packet records[MAX_RECORDS];
static unsigned char file_data[32768];
static const unsigned char probe_data[2] = {0x7f, 0};
static void on_signal(int sig) { (void)sig; interrupted = 1; }

#ifdef DSI_LUT_TEST
static uint32_t registers[1024];
static unsigned headers, config_writes, video_writes, payload_words, long_headers, total_words;
static uint64_t test_time;
static uint32_t rd(unsigned off) { return registers[off / 4]; }
static void wr(unsigned off, uint32_t value) {
    assert(off == CMD_MODE_CFG || off == VID_MODE_CFG || off == GEN_HDR || off == GEN_PLD_DATA);
    if (off == GEN_PLD_DATA) {
        const struct packet *p = &records[headers];
        unsigned n = payload_words * 4;
        assert(p->dt == 0x29 && n + 4 <= p->length && payload_words < 16);
        assert(value == ((uint32_t)p->data[n] | ((uint32_t)p->data[n+1] << 8) |
                         ((uint32_t)p->data[n+2] << 16) | ((uint32_t)p->data[n+3] << 24)));
        ++payload_words; ++total_words;
    } else if (off == GEN_HDR) {
        const struct packet *p = &records[headers];
        assert((rd(CMD_MODE_CFG) & GEN_WRITE_LP_BITS) == (use_lp ? GEN_WRITE_LP_BITS : 0));
        assert(rd(VID_MODE_CFG) == (use_lp ? 0x0000bf02u : 0x00003f02u));
        if (p->dt == 0x29) {
            assert(value == (0x29u | (p->length << 8)));
            assert(payload_words * 4 == p->length); ++long_headers;
        } else {
            assert(value == (0x23u | ((unsigned)p->data[0] << 8) | ((unsigned)p->data[1] << 16)));
            assert(payload_words == 0);
        }
        ++headers; payload_words = 0;
    } else if (off == CMD_MODE_CFG) ++config_writes;
    else ++video_writes;
    registers[off / 4] = value;
}
static uint64_t now_us(void) { return ++test_time; }
static void pause_us(unsigned us) { test_time += us; }
#else
static volatile uint32_t *registers;
static uint32_t rd(unsigned off) { return registers[off / 4]; }
static void wr(unsigned off, uint32_t value) {
    registers[off / 4] = value;
    __sync_synchronize();
    (void)rd(off);
}
static uint64_t now_us(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts)) { perror("clock_gettime"); exit(1); }
    return (uint64_t)ts.tv_sec * 1000000 + ts.tv_nsec / 1000;
}
static void pause_us(unsigned us) {
    struct timespec ts = {us / 1000000, (long)(us % 1000000) * 1000};
    while (nanosleep(&ts, &ts) && errno == EINTR && !interrupted) {}
}
#endif

static int wait_status(uint32_t mask, uint32_t expected) {
    uint64_t deadline = now_us() + 100000;
    do {
        if ((rd(CMD_PKT_STATUS) & mask) == expected) return 0;
        if (interrupted) return -1;
        pause_us(10);
    } while (now_us() < deadline);
    fprintf(stderr, "FIFO timeout: CMD_PKT_STATUS=%08x\n", rd(CMD_PKT_STATUS));
    return -1;
}

static int short_is(const struct packet *p, unsigned reg, unsigned value) {
    return p->dt == 0x23 && p->length == 2 && p->data[0] == reg && p->data[1] == value;
}
static int load_file(const char *name) {
    FILE *f = fopen(name, "rb");
    size_t length, offset = 0, count = 0, i, end, image_bytes = 0;
    if (!f) { perror(name); return -1; }
    length = fread(file_data, 1, sizeof(file_data), f);
    if (ferror(f) || fgetc(f) != EOF) { fclose(f); goto invalid; }
    fclose(f);
    while (offset < length) {
        struct packet *p;
        if (offset + 3 > length || count >= MAX_RECORDS) goto invalid;
        p = &records[count++];
        p->dt = file_data[offset]; p->delay = file_data[offset+1];
        p->length = file_data[offset+2]; p->data = file_data+offset+3;
        offset += 3 + p->length;
        if (offset > length) goto invalid;
    }
    if (count < 4 || !short_is(&records[0], 0x60, 0xa6) ||
        records[1].length != 2 || records[1].dt != 0x23 ||
        records[1].data[0] != 0x61 || records[1].data[1] < 1 || records[1].data[1] > 64)
        goto invalid;
    end = count;
    if (short_is(&records[end-1], 0x50, 0x0c)) --end;
    if (!short_is(&records[end-1], 0x63, 0) &&
        !short_is(&records[end-1], 0x63, 0x0c)) goto invalid;
    for (i = 2; i < end-1; ++i) {
        if (records[i].dt != 0x29 || records[i].length < 4 ||
            records[i].length > 64 || records[i].length % 4) goto invalid;
        for (unsigned n = 0; n < records[i].length; n += 4) {
            const unsigned char *d = records[i].data + n;
            if (d[0] != d[1] || d[0] != d[2] || d[0] != d[3]) goto invalid;
        }
        image_bytes += records[i].length / 4;
    }
    if (image_bytes != 4096) goto invalid;
    printf("Validated: %u phases, 4096 bytes, %u packets (%u long data packets)\n",
           records[1].data[1], (unsigned)count, (unsigned)end-3);
    return (int)count;
invalid:
    fprintf(stderr, "Invalid long-write LUT binary; regenerate with lut_upload.py and --format binary\n");
    return -1;
}

int main(int argc, char **argv) {
    int count, index, ret = 1, dry = 0, probe = 0, payload_dirty = 0;
    uint32_t old_cmd, hs_cmd, old_vid, hs_vid;
#ifndef DSI_LUT_TEST
    int fd;
    void *map;
#endif
    if (argc >= 2 && (!strcmp(argv[1], "--lp") || !strcmp(argv[1], "--hs"))) {
        use_lp = !strcmp(argv[1], "--lp"); argv++; argc--;
    }
    if (argc == 3 && !strcmp(argv[1], "--dry-run")) { dry = 1; argv++; argc--; }
    if (argc == 3 && !strcmp(argv[1], "--probe")) {
        char *end;
        long n = strtol(argv[2], &end, 10);
        if (!*argv[2] || *end || n < 1 || n > MAX_RECORDS) return 1;
        count = (int)n; probe = 1;
        /* Register 7f is ignored by the current FPGA CSR bank: no LUT/power action. */
        for (index = 0; index < count; ++index) {
            records[index].dt = 0x23; records[index].delay = 1;
            records[index].length = 2; records[index].data = probe_data;
        }
    } else {
        if (argc != 2) {
            fprintf(stderr, "Usage: %s [--hs|--lp] [--dry-run] upload.bin\n"
                    "       %s --probe 4096  (ignored register; isolate command traffic)\n",
                    argv[0], argv[0]);
            return 1;
        }
        count = load_file(argv[1]);
        if (count < 0) return 1;
    }
    if (dry) return 0;
    signal(SIGINT, on_signal); signal(SIGTERM, on_signal);
#ifdef DSI_LUT_TEST
    registers[MODE_CFG / 4] = use_lp ? 1 : 0; /* LP initialization before video. */
    registers[CMD_PKT_STATUS / 4] = FIFO_EMPTY;
    registers[CMD_MODE_CFG / 4] = use_lp ? 0 : GEN_WRITE_LP_BITS;
    registers[VID_MODE_CFG / 4] = use_lp ? 0x00003f02 : 0x0000bf02;
#else
    fd = open("/dev/mem", O_RDWR | O_SYNC);
    if (fd < 0) { perror("/dev/mem"); return 1; }
    map = mmap(NULL, 0x1000, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0xff640000UL);
    if (map == MAP_FAILED) { perror("mmap"); close(fd); return 1; }
    registers = map;
#endif
    old_cmd = rd(CMD_MODE_CFG); old_vid = rd(VID_MODE_CFG);
    hs_cmd = use_lp ? old_cmd | GEN_WRITE_LP_BITS : old_cmd & ~GEN_WRITE_LP_BITS;
    hs_vid = use_lp ? old_vid | VID_LP_CMD_EN : old_vid & ~VID_LP_CMD_EN;
    printf("Before: MODE=%08x VID=%08x CMD=%08x STATUS=%08x\n",
           rd(MODE_CFG), old_vid, old_cmd, rd(CMD_PKT_STATUS));
    if (!use_lp && (rd(MODE_CFG) & 1)) { fprintf(stderr, "HS runtime upload requires video mode\n"); goto cleanup; }
    if (wait_status(FIFO_EMPTY, FIFO_EMPTY)) goto cleanup;
    if (old_cmd != hs_cmd) wr(CMD_MODE_CFG, hs_cmd);
    if (old_vid != hs_vid) wr(VID_MODE_CFG, hs_vid);
    printf("Session %s: MODE=%08x VID=%08x CMD=%08x\n",
           use_lp ? "LP" : "HS", rd(MODE_CFG), rd(VID_MODE_CFG), rd(CMD_MODE_CFG));
    for (index = 0; index < count; ++index) {
        const struct packet *p = &records[index];
        unsigned delay = p->delay * 1000;
        uint32_t hdr;
        if (interrupted || (!use_lp && (rd(MODE_CFG) & 1)) || rd(VID_MODE_CFG) != hs_vid ||
            rd(CMD_MODE_CFG) != hs_cmd) {
            fprintf(stderr, "Interrupted or host configuration changed at record %d\n", index + 1);
            goto restore;
        }
        if (p->dt == 0x29) {
            for (unsigned n = 0; n < p->length; n += 4) {
                if (wait_status(1u << 3, 0)) goto restore;
                wr(GEN_PLD_DATA, (uint32_t)p->data[n] | ((uint32_t)p->data[n+1] << 8) |
                                 ((uint32_t)p->data[n+2] << 16) | ((uint32_t)p->data[n+3] << 24));
                payload_dirty = 1;
            }
            hdr = 0x29u | (p->length << 8);
        } else hdr = 0x23u | ((uint32_t)p->data[0] << 8) | ((uint32_t)p->data[1] << 16);
        if (wait_status(FIFO_FULL, 0)) goto restore;
        wr(GEN_HDR, hdr);
        payload_dirty = 0;
        if (wait_status(FIFO_EMPTY, FIFO_EMPTY)) goto restore;
        /* Conservative spacing, including records with zero DTS delay. */
        pause_us(delay > 1000 ? delay : 1000);
        if ((index + 1) % 256 == 0) printf("Sent %d/%d\n", index + 1, count);
    }
    if (!interrupted) ret = 0;
restore:
    /* Leave time for the last fetched header to reach the link before restore. */
    pause_us(20000);
    if (old_vid != hs_vid && rd(VID_MODE_CFG) == hs_vid) wr(VID_MODE_CFG, old_vid);
    if (old_cmd != hs_cmd && rd(CMD_MODE_CFG) == hs_cmd) wr(CMD_MODE_CFG, old_cmd);
    if (payload_dirty) fprintf(stderr, "Payload FIFO has uncommitted bytes; restart the DSI host before retry.\n");
    else if (ret && !probe) fprintf(stderr, "Upload stopped; retry the entire image from BEGIN.\n");
cleanup:
    printf("After: MODE=%08x VID=%08x CMD=%08x STATUS=%08x\n",
           rd(MODE_CFG), rd(VID_MODE_CFG), rd(CMD_MODE_CFG), rd(CMD_PKT_STATUS));
#ifdef DSI_LUT_TEST
    if (!ret) { assert(headers == (unsigned)count); assert(config_writes == 2);
        assert(video_writes == 2); assert(rd(VID_MODE_CFG) == old_vid);
        assert(rd(CMD_MODE_CFG) == old_cmd);
        printf("MOCK PASS: %u headers (%u long), %u payload words, %u CMD/%u VID writes, zero MODE/timing writes\n",
               headers, long_headers, total_words, config_writes, video_writes); }
#else
    munmap(map, 0x1000); close(fd);
#endif
    if (!ret) puts(probe ? "Probe sent; compare display alignment." :
                         "Sequence sent; FPGA commit status is not readable.");
    return ret;
}
