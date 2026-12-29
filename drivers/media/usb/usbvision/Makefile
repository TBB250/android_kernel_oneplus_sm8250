usbvision-objs  := usbvision-core.o usbvision-video.o usbvision-i2c.o usbvision-cards.o

obj-$(CONFIG_VIDEO_USBVISION) += usbvision.o

ccflags-y += -Idrivers/media/tuners
CFLAGS_REMOVE_usbvision-core.o += -mgeneral-regs-only
