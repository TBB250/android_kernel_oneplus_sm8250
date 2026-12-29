obj-$(CONFIG_INFINIBAND_QEDR) := qedr.o

qedr-y := main.o verbs.o qedr_roce_cm.o qedr_iw_cm.o
CFLAGS_REMOVE_verbs.o += -mgeneral-regs-only
