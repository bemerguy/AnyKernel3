# The bootloader reads the partitions below through the stock vbmeta. When it is unlocked, changed
# contents are accepted, but a partition without a valid AVB footer in its last 64 bytes sends the
# phone to Download Mode. vbmeta itself is write-protected by the bootloader, except in Odin.
AVB_DIR=${AVB_DIR:-/dev/block/by-name}
AVB_TMP=${AVB_TMP:-/tmp}

avb_hex() { dd if="$1" bs=1 skip="$2" count="$3" 2>/dev/null | od -An -v -tx1 | tr -d ' \n'; }
avb_size() { blockdev --getsize64 "$1" 2>/dev/null || wc -c < "$1"; }

# avb_be <value> <bytes>: big-endian integer below 2 GiB. mksh has 32-bit arithmetic.
avb_be() {
  avb_i=$2
  while [ "$avb_i" -gt 0 ]; do
    avb_i=$((avb_i - 1))
    [ $avb_i -gt 3 ] && printf '\000' && continue
    printf "\\$(printf %03o $((($1 >> (avb_i * 8)) & 255)))"
  done
}
avb_zero() { dd if=/dev/zero bs=1 count="$1" 2>/dev/null; }

# True when the stock verification is on
avb_active() {
  [ "$(avb_hex "$AVB_DIR/vbmeta" 0 4)" = 41564230 ] || return 1
  # VERIFICATION_DISABLED
  [ $((0x$(avb_hex "$AVB_DIR/vbmeta" 123 1) & 2)) = 0 ]
}

# True when the footer of a partition points to a vbmeta struct without flags
avb_valid() {
  avb_s=$(avb_size "$1")
  [ "$(avb_hex "$1" $((avb_s - 64)) 4)" = 41564266 ] || return 1
  [ "$(avb_hex "$1" $((avb_s - 44)) 4)" = 00000000 ] || return 1
  avb_o=$((0x$(avb_hex "$1" $((avb_s - 40)) 4)))
  [ "$avb_o" -gt 0 ] && [ "$avb_o" -lt "$avb_s" ] || return 1
  [ "$(avb_hex "$1" "$avb_o" 4)" = 41564230 ] || return 1
  [ "$(avb_hex "$1" $((avb_o + 120)) 4)" = 00000000 ]
}

# avb_write <partition>: writes an unsigned vbmeta struct and its footer in the last 4 KiB
avb_write() {
  avb_p=$AVB_DIR/$1
  avb_s=$(avb_size "$avb_p")
  avb_len=$((avb_s - 4096))
  avb_sum=$(dd if="$avb_p" bs=4096 count=$((avb_len / 4096)) 2>/dev/null | sha256sum | cut -c1-64)
  [ ${#avb_sum} = 64 ] || return 1
  avb_d=$(((132 + ${#1} + 32 + 7) / 8 * 8))
  {
    printf AVB0; avb_be 1 4; avb_be 0 4; avb_be 0 8; avb_be 192 8; avb_zero 76
    avb_be "$avb_d" 8; avb_zero 16; printf BandidOS; avb_zero 120
    avb_be 2 8; avb_be $((avb_d - 16)) 8; avb_be "$avb_len" 8; printf sha256; avb_zero 26
    avb_be ${#1} 4; avb_be 0 4; avb_be 32 4; avb_zero 64
    printf %s "$1"
    avb_n=0
    while [ $avb_n -lt 64 ]; do
      avb_b=$(printf %s "$avb_sum" | cut -c$((avb_n + 1))-$((avb_n + 2)))
      avb_be $((0x$avb_b)) 1
      avb_n=$((avb_n + 2))
    done
    avb_zero $((192 - 132 - ${#1} - 32)); avb_zero 3584
    printf AVBf; avb_be 1 4; avb_be 0 4; avb_be "$avb_len" 8; avb_be "$avb_len" 8; avb_be 448 8
    avb_zero 28
  } > "$AVB_TMP/avb_tail.img"
  [ "$(wc -c < "$AVB_TMP/avb_tail.img")" -eq 4096 ] || return 1
  blockdev --setrw "$avb_p" 2>/dev/null
  dd if="$AVB_TMP/avb_tail.img" of="$avb_p" bs=4096 seek=$((avb_len / 4096)) conv=notrunc 2>/dev/null
  rm -f "$AVB_TMP/avb_tail.img"
  sync
  avb_valid "$avb_p"
}

# avb_fix <partition>: 0 when the bootloader accepts the partition
avb_fix() {
  [ -e "$AVB_DIR/$1" ] || return 0
  avb_valid "$AVB_DIR/$1" && return 0
  avb_s=$(avb_size "$AVB_DIR/$1")
  # never overwrite data
  [ "$(dd if="$AVB_DIR/$1" bs=4096 skip=$((avb_s / 4096 - 1)) count=1 2>/dev/null | tr -d '\000\377' | wc -c)" -eq 0 ] ||
    return 1
  avb_write "$1"
}

# Checks what the installers do not write. Prints the partition that has no fix.
avb_check() {
  avb_active || return 0
  # Some kernels disable vbmeta_samsung. The bootloader rejects a chained vbmeta with flags.
  if [ -e "$AVB_DIR/vbmeta_samsung" ] && grep -q vbmeta_samsung "$AVB_DIR/vbmeta" 2>/dev/null &&
      [ "$(avb_hex "$AVB_DIR/vbmeta_samsung" 120 4)" != 00000000 ]; then
    blockdev --setrw "$AVB_DIR/vbmeta_samsung" 2>/dev/null
    avb_be 0 4 | dd of="$AVB_DIR/vbmeta_samsung" bs=1 seek=120 conv=notrunc 2>/dev/null
    sync
  fi
  for avb_part in recovery prism optics; do
    avb_fix $avb_part || { echo $avb_part; return 1; }
  done
}
