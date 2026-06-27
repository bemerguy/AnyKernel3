### AnyKernel3 Ramdisk Mod Script
## osm0sis @ xda-developers

### AnyKernel setup
# begin properties
properties() { '
kernel.string=Bandido Kernel by fbs @ xda-developers
do.devicecheck=1
do.modules=0
do.systemless=1
do.cleanup=1
do.cleanuponabort=0
device.name1=r8q
device.name2=r8qxx
device.name3=r8qxxx
supported.versions=
supported.patchlevels=
'; } # end properties

### AnyKernel install
## boot files attributes
boot_attributes() {
set_perm_recursive 0 0 755 644 $RAMDISK/*;
set_perm_recursive 0 0 750 750 $RAMDISK/init* $RAMDISK/sbin;
} # end attributes

# boot shell variables
BLOCK=/dev/block/platform/soc/1d84000.ufshc/by-name/boot;
IS_SLOT_DEVICE=0;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=0;

# import functions/variables and setup patching - see for reference (DO NOT REMOVE)
. tools/ak3-core.sh;

# boot install
dump_boot; # use split_boot to skip ramdisk unpack, e.g. for devices with init_boot ramdisk

# begin cmdline changes
oneui=$(file_getprop /system/build.prop ro.build.version.oneui);
if [ -n "$oneui" ]; then
   patch_cmdline "android.is_aosp" "android.is_aosp=0";
else
   patch_cmdline "android.is_aosp" "android.is_aosp=1";
fi

write_boot; # use flash_boot to skip ramdisk repack, e.g. for devices with init_boot ramdisk

## end boot install

# dtbo install
BLOCK=/dev/block/by-name/dtbo;
[ -f dtbo.img ] && flash_dtbo;
