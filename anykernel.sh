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
PATCH_VBMETA_FLAG=auto;

# import functions/variables and setup patching - see for reference (DO NOT REMOVE)
. tools/ak3-core.sh;

# boot install
dump_boot; # use split_boot to skip ramdisk unpack, e.g. for devices with init_boot ramdisk

# begin cmdline changes
# mount system partition to inspect build.prop for OneUI detection if available
mount -o ro /system 2>/dev/null || mount -o ro /system_root 2>/dev/null;
if [ ! -f /system/build.prop ] && [ ! -f /system/system/build.prop ] && [ ! -f /system_root/system/build.prop ]; then
    mount -o ro /dev/block/mapper/system /system 2>/dev/null || mount -o ro /dev/block/mapper/system /system_root 2>/dev/null;
fi

oneui="";
for prop in /system/build.prop /system/system/build.prop /system_root/system/build.prop /system_root/build.prop /system/system/etc/build.prop; do
    if [ -f "$prop" ]; then
        oneui=$(file_getprop "$prop" ro.build.version.oneui);
        [ -z "$oneui" ] && oneui=$(file_getprop "$prop" ro.build.version.sep);
        [ -n "$oneui" ] && break;
    fi;
done;

is_oneui=0;
if [ -n "$oneui" ]; then
    is_oneui=1;
elif [ -f "$RAMDISK/dpolicy" ] || grep -qE "prism|optics" "$RAMDISK/fstab.qcom" 2>/dev/null; then
    is_oneui=1;
fi;

if [ "$is_oneui" -eq 1 ]; then
    ui_print " ";
    ui_print "Detected ROM: Samsung OneUI (is_aosp=0)";
    patch_cmdline "android.is_aosp" "android.is_aosp=0";
else
    ui_print " ";
    ui_print "Detected ROM: AOSP / LineageOS (is_aosp=1)";
    patch_cmdline "android.is_aosp" "android.is_aosp=1";
fi

write_boot; # use flash_boot to skip ramdisk repack, e.g. for devices with init_boot ramdisk

## end boot install

# dtbo install
BLOCK=/dev/block/by-name/dtbo;
[ -f dtbo.img ] && flash_dtbo;

# lmkd swap_free_low_percentage optimization & Samsung DHA process limits
mount /data 2>/dev/null;
if [ -d /data ]; then
    mkdir -p /data/adb/service.d /data/adb/post-fs-data.d 2>/dev/null;

    # Props read by lmkd and system_server at startup
    cat << 'EOF' > /data/adb/post-fs-data.d/99_bandido_lmkd.sh
#!/system/bin/sh
PATH=/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk:$PATH

# Self-destruct if Bandido Kernel is not active
if ! grep -qi "Bandido" /proc/version; then
    rm -f "$0"
    exit 0
fi

resetprop -n ro.lmk.swap_free_low_percentage 5
resetprop -n ro.slmk.swap_free_low_percentage 5
# Samsung lmkd rescales swap_free_low_percentage by SwapTotal against
# base_swaptotal (3072 -> 19% on the 8GB zram); 4300 keeps it at 5%
resetprop -n ro.slmk.base_swaptotal 4300
resetprop -n sys.lmk.slmk_16up_swap_free_low_percentage 5
resetprop -n sys.lmk.slmk_16up_swap_used_threshold_kb 7500000
resetprop -n ro.slmk.dha_empty_max 64
resetprop -n ro.slmk.dha_cached_max 8
resetprop -n ro.slmk.2nd.dha_empty_max 64
resetprop -n ro.slmk.2nd.dha_cached_max 8
EOF

    # Chimera must be disabled after system_server, which re-enables it on boot
    cat << 'EOF' > /data/adb/service.d/99_bandido_lmkd.sh
#!/system/bin/sh
PATH=/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk:$PATH

# Self-destruct if Bandido Kernel is not active
if ! grep -qi "Bandido" /proc/version; then
    rm -f "$0"
    exit 0
fi

until [ "$(getprop sys.boot_completed)" = "1" ]; do
    sleep 1
done

# Disable Samsung Chimera (falls back to AOSP strict LRU)
resetprop -p persist.config.chimera.enable false
resetprop -n persist.config.chimera.enable false

# Reload lmkd in place: killing it repeatedly makes init reboot the
# device, since lmkd is a critical service
setprop lmkd.reinit 0
setprop lmkd.reinit 1
EOF

    chmod 755 /data/adb/post-fs-data.d/99_bandido_lmkd.sh /data/adb/service.d/99_bandido_lmkd.sh;
fi;

