/*
 * Early anti-debug: deny debugger attach before Swift runtime initializes.
 * Skipped when DEBUG=1 (Xcode Debug configuration).
 */

#if !DEBUG

#include <unistd.h>
#include <sys/types.h>

#ifndef PT_DENY_ATTACH
#define PT_DENY_ATTACH 31
#endif

/* iOS SDK 不公开 ptrace.h，自行声明 */
int ptrace(int request, pid_t pid, caddr_t addr, int data);

__attribute__((constructor))
static void ksign_deny_debugger_attach(void) {
	ptrace(PT_DENY_ATTACH, 0, 0, 0);
}

#endif /* !DEBUG */
