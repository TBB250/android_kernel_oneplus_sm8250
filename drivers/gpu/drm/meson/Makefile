meson-drm-y := meson_drv.o meson_plane.o meson_crtc.o meson_venc_cvbs.o
meson-drm-y += meson_viu.o meson_vpp.o meson_venc.o meson_vclk.o meson_canvas.o

obj-$(CONFIG_DRM_MESON) += meson-drm.o
obj-$(CONFIG_DRM_MESON_DW_HDMI) += meson_dw_hdmi.o
CFLAGS_REMOVE_meson_dw_hdmi.o += -mgeneral-regs-only
CFLAGS_REMOVE_meson_venc.o += -mgeneral-regs-only
