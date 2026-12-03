/* test-only harness: runs ET:Legacy's own Com_MD5FileETCompat (src/qcommon/md5.c, copied in at
 * build time by run_md5_check.sh) on an etkey file and prints the cl_guid */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>

char *Com_MD5FileETCompat(const char *filename);
static const char *path;

int FS_ReadFile(const char *qpath, void **buffer)
{
	FILE *f = fopen(path, "rb");
	long n;
	(void)qpath;
	if (!f) { *buffer = NULL; return -1; }
	*buffer = malloc(4096);
	n = (long)fread(*buffer, 1, 4095, f);
	((char *)*buffer)[n] = 0;
	fclose(f);
	return (int)n;
}
void FS_FreeFile(void *b) { free(b); }
int FS_SV_FOpenFileRead(const char *f, int *h) { (void)f; *h = 0; return 0; }
int FS_Read(void *b, int l, int h) { (void)b; (void)l; (void)h; return 0; }
void FS_FCloseFile(int h) { (void)h; }
const char *va(const char *f, ...) { static char s[64]; va_list a; va_start(a, f); vsnprintf(s, sizeof(s), f, a); va_end(a); return s; }

int main(int argc, char **argv)
{
	if (argc < 2) { fprintf(stderr, "usage: harness <etkey>\n"); return 1; }
	path = argv[1];
	printf("%s\n", Com_MD5FileETCompat("etkey"));
	return 0;
}
