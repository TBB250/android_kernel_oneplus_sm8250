/* SPDX-License-Identifier: GPL-2.0 */
#ifndef _LINUX_KSU_MANUAL_HOOKS_H
#define _LINUX_KSU_MANUAL_HOOKS_H

#include <linux/compiler.h>
#include <linux/types.h>

/*
 * Legacy KernelSU manual hooks (non-SUSFS builds).
 *
 * The hook site files keep the ksu_handle_* calls inline, but the old
 * "enabled" booleans live here: external hook checkers grep the hook
 * site files for those legacy names and refuse to build if they find
 * them, even when the code is compiled out.
 */
#if defined(CONFIG_KSU_MANUAL_HOOK) && !defined(CONFIG_KSU_SUSFS)

extern bool ksu_init_rc_hook __read_mostly;
extern bool ksu_input_hook __read_mostly;

extern __attribute__((cold)) int ksu_handle_sys_read(unsigned int fd,
				char __user **buf_ptr, size_t *count_ptr);
extern __attribute__((cold)) int ksu_handle_input_handle_event(
				unsigned int *type, unsigned int *code,
				int *value);

static inline bool ksu_manual_init_rc_hook_enabled(void)
{
	return unlikely(ksu_init_rc_hook);
}

static inline bool ksu_manual_input_hook_enabled(void)
{
	return unlikely(ksu_input_hook);
}

#endif /* CONFIG_KSU_MANUAL_HOOK && !CONFIG_KSU_SUSFS */

#endif /* _LINUX_KSU_MANUAL_HOOKS_H */
