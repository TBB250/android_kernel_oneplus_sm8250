# SPDX-License-Identifier: GPL-2.0-only

ccflags-y += -I$(srctree)/techpack/camera-oneplus/include/uapi
ccflags-y += -I$(srctree)/techpack/camera-oneplus/drivers/cam_utils
ccflags-y += -I$(srctree)/techpack/camera-oneplus/drivers/cam_cpas/include
ccflags-y += -I$(srctree)/techpack/camera-oneplus/drivers/cam_sensor_module/cam_sensor_io
ccflags-y += -I$(srctree)/techpack/camera-oneplus/drivers/cam_sensor_module/cam_res_mgr
ccflags-y += -I$(srctree)/techpack/camera-oneplus/drivers/cam_sensor_module/cam_sensor_utils
ccflags-y += -I$(srctree)/techpack/camera-oneplus/drivers/cam_req_mgr
ccflags-y += -I$(srctree)/techpack/camera-oneplus/drivers/cam_sensor_module/cam_cci
ccflags-y += -I$(srctree)/techpack/camera-oneplus/drivers/cam_smmu
ccflags-y += -I$(srctree)/techpack/camera-oneplus/drivers/cam_core/
ccflags-y += -I$(srctree)/techpack/camera-oneplus/drivers/cam_sensor_module/cam_ois/onsemi_fw/

obj-$(CONFIG_SPECTRA_CAMERA) += onsemi_fw/

obj-$(CONFIG_SPECTRA_CAMERA) += cam_ois_dev.o cam_ois_core.o cam_ois_soc.o

# Allow float/double AST parsing in vendor OIS firmware files for Clang 24
CFLAGS_REMOVE_onsemi_fw/LC898124/Accuracy.o += -mgeneral-regs-only
CFLAGS_REMOVE_onsemi_fw/LC898124/E2PromCmd.o += -mgeneral-regs-only
CFLAGS_REMOVE_onsemi_fw/LC898124/HighLevelCmd.o += -mgeneral-regs-only
CFLAGS_REMOVE_onsemi_fw/LC898124/OisCmd.o += -mgeneral-regs-only
CFLAGS_REMOVE_onsemi_fw/LC898124/OisFRA.o += -mgeneral-regs-only
CFLAGS_REMOVE_onsemi_fw/LC898124/bmi2.o += -mgeneral-regs-only
CFLAGS_REMOVE_onsemi_fw/LC898128/Accuracy.o += -mgeneral-regs-only
CFLAGS_REMOVE_onsemi_fw/LC898128/FlsCmd.o += -mgeneral-regs-only
CFLAGS_REMOVE_onsemi_fw/LC898128/OisCmd.o += -mgeneral-regs-only
CFLAGS_REMOVE_onsemi_fw/LC898128/OisFRA.o += -mgeneral-regs-only
CFLAGS_REMOVE_onsemi_fw/LC898128/PhoneUpdate.o += -mgeneral-regs-only
