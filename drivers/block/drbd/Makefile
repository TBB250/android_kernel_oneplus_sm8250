# SPDX-License-Identifier: GPL-2.0
drbd-y := drbd_bitmap.o drbd_proc.o
drbd-y += drbd_worker.o drbd_receiver.o drbd_req.o drbd_actlog.o
drbd-y += drbd_main.o drbd_strings.o drbd_nl.o
drbd-y += drbd_interval.o drbd_state.o
drbd-y += drbd_nla.o
drbd-$(CONFIG_DEBUG_FS) += drbd_debugfs.o

obj-$(CONFIG_BLK_DEV_DRBD)     += drbd.o
CFLAGS_REMOVE_drbd_main.o += -mgeneral-regs-only
CFLAGS_REMOVE_drbd_nl.o += -mgeneral-regs-only
CFLAGS_REMOVE_drbd_receiver.o += -mgeneral-regs-only
