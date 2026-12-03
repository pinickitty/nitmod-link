/* minimal stand-in for ET:Legacy's q_shared.h, enough to compile src/qcommon/md5.c alone */
#pragma once
#include <stdint.h>
#include <string.h>
#include <ctype.h>
#include <stdio.h>
typedef unsigned char byte;
typedef int fileHandle_t;
int FS_SV_FOpenFileRead(const char *f, fileHandle_t *h);
int FS_Read(void *b, int l, fileHandle_t h);
void FS_FCloseFile(fileHandle_t h);
int FS_ReadFile(const char *q, void **b);
void FS_FreeFile(void *b);
#define Q_strncpyz(d, s, n) strncpy(d, s, n)
#define Q_strcat(d, n, s) strncat(d, s, (n) - strlen(d) - 1)
const char *va(const char *f, ...);
#define Com_Memcpy memcpy
#define Com_Memset memset
