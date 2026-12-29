carl9170-objs := main.o usb.o cmd.o mac.o phy.o led.o fw.o tx.o rx.o
carl9170-$(CONFIG_CARL9170_DEBUGFS) += debug.o

obj-$(CONFIG_CARL9170) += carl9170.o
CFLAGS_REMOVE_rx.o += -mgeneral-regs-only
CFLAGS_REMOVE_tx.o += -mgeneral-regs-only
