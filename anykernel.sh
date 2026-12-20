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
sdk="";
for prop in /system/build.prop /system/system/build.prop /system_root/system/build.prop /system_root/build.prop /system/system/etc/build.prop; do
    if [ -f "$prop" ]; then
        [ -z "$sdk" ] && sdk=$(file_getprop "$prop" ro.build.version.sdk);
        oneui=$(file_getprop "$prop" ro.build.version.oneui);
        [ -z "$oneui" ] && oneui=$(file_getprop "$prop" ro.build.version.sep);
        [ -n "$oneui" ] && break;
    fi;
done;
if [ -z "$sdk" ]; then
    os_major=$(grep '^os_version=' "$SPLITIMG/header" 2>/dev/null | cut -d= -f2 | cut -d. -f1);
    case "$os_major" in
        ''|*[!0-9]*) ;;
        *) sdk=$((os_major + 20)) ;;
    esac;
fi;

is_oneui=0;
if [ -n "$oneui" ]; then
    is_oneui=1;
elif [ -f "$RAMDISK/dpolicy" ] || grep -qE "prism|optics" "$RAMDISK/fstab.qcom" 2>/dev/null; then
    is_oneui=1;
fi;

# Stock OneUI <= 5.1 (Android 13) encrypts /data with Samsung's Knox
# SDP/DDAR fscrypt extensions, which this tree lacks: vold can't unlock
# /data and the device bootloops. OneUI ports on Android 16 and AOSP use
# plain fscrypt and boot fine encrypted.
data_encrypted() {
    local fstab f;
    # Flashed from a running Android (kernel flasher app): trust vold
    if ps -A 2>/dev/null | grep zygote | grep -qv grep; then
        [ "$(getprop ro.crypto.state)" = "encrypted" ];
        return;
    fi;
    mount /data 2>/dev/null;
    mount /metadata 2>/dev/null;
    if grep -q " /data " /proc/mounts; then
        # FBE markers created by vold
        [ -d /data/unencrypted ] || [ -d /data/misc/vold/user_keys ] && return 0;
    else
        # Metadata-encrypted /data can't be mounted without decryption
        [ -d /metadata/vold/metadata_encryption ] && return 0;
    fi;
    # A freshly formatted /data is encrypted again on first boot unless
    # the fstab no longer asks for it; init prefers vendor over ramdisk
    for f in /odm/etc/fstab.* /vendor/etc/fstab.* $RAMDISK/fstab.*; do
        if [ -f "$f" ] && awk '$1 !~ /^#/ && $2 == "/data"' "$f" | grep -q .; then
            fstab=$f;
            break;
        fi;
    done;
    [ -n "$fstab" ] && awk '$1 !~ /^#/ && $2 == "/data"' "$fstab" | grep -qE "(fileencryption|forceencrypt|forcefdeorfbe)=";
}

if [ "$is_oneui" -eq 1 ] && [ -n "$sdk" ] && [ "$sdk" -le 33 ] && data_encrypted; then
    abort "! Stock OneUI (Android $sdk) with encrypted" \
          "! /data detected. Bandido lacks Samsung's" \
          "! Knox SDP/DDAR encryption, so this ROM" \
          "! would bootloop. Nothing was flashed." \
          " " \
          "To use Bandido here, remove encryption" \
          "(this ERASES internal storage):" \
          " 1. Back up everything you need" \
          " 2. TWRP: Wipe > Format Data > type yes" \
          " 3. Reboot to recovery" \
          " 4. Flash multidisabler (removes" \
          "    encryption from the fstab)" \
          " 5. Flash Bandido again, then boot" \
          " " \
          "Don't boot Android between steps 2-5," \
          "or /data gets encrypted again.";
fi;

# Rebuild boot.img from a clean r8q Header v2 template, preserving only
# the ROM's ramdisk and header text fields (cmdline, os_version, etc.).
# This strips any foreign kernel's broken header, offsets, AVB/SEAndroid
# footers, or missing DTB slot while staying compatible with Stock OneUI,
# LineageOS/AOSP, and ported OneUI ROMs.
if [ -f "$AKHOME/boot_template.img" ]; then
    part_sz=$(wc -c < "$BOOTIMG");
    old_name=$(grep '^name=' "$SPLITIMG/header" 2>/dev/null | cut -d= -f2-);
    old_cmdline=$(grep '^cmdline=' "$SPLITIMG/header" 2>/dev/null | cut -d= -f2-);
    old_os_ver=$(grep '^os_version=' "$SPLITIMG/header" 2>/dev/null | cut -d= -f2-);
    old_os_pl=$(grep '^os_patch_level=' "$SPLITIMG/header" 2>/dev/null | cut -d= -f2-);

    rm -f "$SPLITIMG/kernel"* "$SPLITIMG/dtb"* "$SPLITIMG/extra"* \
          "$SPLITIMG/recovery_dtbo"* "$SPLITIMG/chromeos" \
          "$SPLITIMG/ramdisk.cpio."* "$SPLITIMG/header" "$SPLITIMG/infotmp";

    cp -f "$AKHOME/boot_template.img" "$BOOTIMG";
    truncate -s "$part_sz" "$BOOTIMG" 2>/dev/null || \
        dd if=/dev/zero bs=1 count=0 seek="$part_sz" of="$BOOTIMG" 2>/dev/null;
    [ "$(wc -c < "$BOOTIMG")" -eq "$part_sz" ] || abort "Failed to prepare clean boot template. Aborting...";

    touch "$SPLITIMG/dtb";
    printf 'HEADER_VER      [2]\n' > "$SPLITIMG/infotmp";
    {
        printf 'name=%s\n' "$old_name";
        printf 'cmdline=%s\n' "$old_cmdline";
        [ -n "$old_os_ver" ] && printf 'os_version=%s\n' "$old_os_ver";
        [ -n "$old_os_pl" ] && printf 'os_patch_level=%s\n' "$old_os_pl";
    } > "$SPLITIMG/header";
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

write_boot; # repacks ramdisk, flashes boot and dtbo

## end boot install

# Verify AVB is disabled on vbmeta (hardware write-protected on UFS LUN 3 in recovery)
# and auto-disable vbmeta_samsung (writable on UFS LUN 0) if still enabled.
if [ -f "$AKHOME/vbmeta_disabled.img" ]; then
    for vbpart in vbmeta vbmeta_samsung; do
        vbblock="";
        for vbdir in /dev/block/by-name /dev/block/bootdevice/by-name /dev/block/platform/soc/1d84000.ufshc/by-name; do
            if [ -e "$vbdir/$vbpart" ]; then
                vbblock="$vbdir/$vbpart";
                break;
            fi;
        done;
        [ -n "$vbblock" ] || continue;

        dd if="$vbblock" of="$AKHOME/vbtmp" bs=4096 count=1 2>/dev/null;
        vb_magic=$(dd if="$AKHOME/vbtmp" bs=1 count=4 2>/dev/null | od -An -tx1 | tr -d ' \n');
        vb_flags=$(dd if="$AKHOME/vbtmp" bs=1 skip=120 count=4 2>/dev/null | od -An -tx1 | tr -d ' \n');
        rm -f "$AKHOME/vbtmp";

        if [ "$vb_magic" != "41564230" ] || [ "$vb_flags" != "00000003" ]; then
            ui_print " ";
            ui_print "Disabling AVB on $vbpart...";
            vbisro=$(blockdev --getro "$vbblock" 2>/dev/null);
            blockdev --setrw "$vbblock" 2>/dev/null;
            dd if=/dev/zero of="$vbblock" bs=4096 2>/dev/null;
            if dd if="$AKHOME/vbmeta_disabled.img" of="$vbblock" bs=4096 2>/dev/null; then
                [ "$vbisro" != 0 ] && blockdev --setro "$vbblock" 2>/dev/null;
            else
                [ "$vbisro" != 0 ] && blockdev --setro "$vbblock" 2>/dev/null;
                ui_print "! Warning: $vbpart is hardware write-protected in recovery" \
                         "! and still has AVB enabled (flags=${vb_flags:-unknown})." \
                         "! If the phone drops to Download Mode, flash" \
                         "! vbmeta_disabled.tar via Odin.";
            fi;
        fi;
    done;
fi;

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
resetprop -n ro.slmk.2nd.swap_free_low_percentage 5
# Samsung lmkd rescales swap_free_low_percentage by SwapTotal against
# base_swaptotal (3072 -> 19% on the 8GB zram); 4300 keeps it at 5%
resetprop -n ro.slmk.base_swaptotal 4300
resetprop -n sys.lmk.slmk_16up_swap_free_low_percentage 5
resetprop -n sys.lmk.slmk_16up_swap_used_threshold_kb 7500000
# Disable Samsung min2x watermark cascade kills and crikill/drkill boosters
# that kill oom_score_adj 0 foreground apps during burst allocations
resetprop -n ro.slmk.disable_min2x_wmark true
resetprop -n persist.device_config.slmkd_native.disable_min2x_wmark true
# Disable Samsung freelimit (which forces a 0.6 * SwapTotal = 5GB free swap floor)
resetprop -n ro.slmk.freelimit_enable false
resetprop -n persist.device_config.slmkd_native.freelimit_enable false
resetprop -n ro.slmk.use_crikill_booster false
resetprop -n ro.slmk.2nd.use_crikill_booster false
resetprop -n persist.device_config.slmkd_native.use_crikill_booster false
resetprop -n ro.slmk.use_drkill_boost false
resetprop -n ro.slmk.2nd.use_drkill_boost false
resetprop -n persist.device_config.slmkd_native.use_drkill_boost false
resetprop -n ro.slmk.use_light_drkill_boost false
resetprop -n persist.device_config.slmkd_native.use_light_drkill_boost false
resetprop -n ro.slmk.enhance_batch_kill false
resetprop -n persist.device_config.slmkd_native.enhance_batch_kill false
resetprop -n ro.slmk.kill_timeout_ms 200
resetprop -n persist.device_config.slmkd_native.kill_timeout_ms 200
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

# Re-apply slmkd_native overrides in case GMS DeviceConfig overwrote them
resetprop -n persist.device_config.slmkd_native.disable_min2x_wmark true
resetprop -n persist.device_config.slmkd_native.freelimit_enable false
resetprop -n persist.device_config.slmkd_native.use_crikill_booster false
resetprop -n persist.device_config.slmkd_native.use_drkill_boost false
resetprop -n persist.device_config.slmkd_native.use_light_drkill_boost false
resetprop -n persist.device_config.slmkd_native.enhance_batch_kill false
resetprop -n persist.device_config.slmkd_native.kill_timeout_ms 200

# Reload lmkd in place: killing it repeatedly makes init reboot the
# device, since lmkd is a critical service
/system/bin/lmkd --reinit 2>/dev/null || setprop lmkd.reinit 1
EOF

    chmod 755 /data/adb/post-fs-data.d/99_bandido_lmkd.sh /data/adb/service.d/99_bandido_lmkd.sh;
fi;

