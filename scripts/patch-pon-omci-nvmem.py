#!/usr/bin/env python3
"""吸收 crysister 的 PON OMCI nvmem 扩展（6 个出厂字符串 cell）。

来源：crysister/rtl9617c-immortalwrt @ a1aca58f3ad8a5533a5eb8ad995ce535cc294159
      （master，ImmortalWrt 移植版）
上游：lyq1996/rtl9617c-openwrt @ fe6378c2e266510f7524853253c58f2477aed3e4

上游的 pon_main.c 只读 "pon-serial" 与 "base-mac" 两个 cell；crysister 额外
暴露 6 个出厂字符串（运营商下发的 OMCI 身份信息）：

    pon-vendor-id / oam-model / equipment-id
    hardware-version / software-version / omcc-version

**只改 DTS 不够** —— 驱动侧必须同步加 sysfs 属性，否则 cell 定义了也没人读。
所以本脚本一次 patch 三处：

  1) pon.h         —— struct rtl9617c_pon 加 6 个 char 字段
  2) pon_main.c    —— 通用字符串读取函数 + 6 个 DEVICE_ATTR_RO + probe 调用
  3) 官方 DTS      —— pon 节点 nvmem-cells/nvmem-cell-names 追加 6 项，
                      并在 nvmem-layout 里补 6 个 cell 节点定义

三个 cell 名长度按 ITU-T G.988 / OMCI 规范取值（vendor/model/omcc 16 字节，
equipment/hw/sw 32 字节），与 crysister 实现逐字一致。

用法：patch-pon-omci-nvmem.py <源码根> <DTS 相对路径>
"""
import pathlib
import re
import sys

PON_DIR = "target/linux/taurus/files-6.18/drivers/net/ethernet/realtek/rtl9617c/pon"

# ---- 1) pon.h：结构体字段 -------------------------------------------------
PON_H_OLD = "\tchar factory_serial_number[17];\n"
PON_H_NEW = (
    "\tchar factory_serial_number[17];\n"
    "\tchar factory_vendor_id[17];\n"
    "\tchar factory_oam_model[17];\n"
    "\tchar factory_equipment_id[33];\n"
    "\tchar factory_hardware_version[33];\n"
    "\tchar factory_software_version[33];\n"
    "\tchar factory_omcc_version[17];\n"
)

# ---- 2) pon_main.c ---------------------------------------------------------
# 2a) 属性宏 + 6 个 sysfs 属性
PM_MACRO_OLD = "DEVICE_ATTR_RO(factory_serial_number);\n"
PM_MACRO_NEW = """DEVICE_ATTR_RO(factory_serial_number);

#define RTL_PON_FACTORY_STRING_ATTR(_name, _field)\t\t\t\t\\
static ssize_t _name##_show(struct device *dev,\t\t\t\t\t\\
\t\t\t    struct device_attribute *attr, char *buf)\t\t\\
{\t\t\t\t\t\t\t\t\t\t\\
\tstruct rtl9617c_pon *pon = dev_get_drvdata(dev);\t\t\t\\
\t\t\t\t\t\t\t\t\t\t\\
\treturn sysfs_emit(buf, "%s\\n", pon->_field);\t\t\t\t\\
}\t\t\t\t\t\t\t\t\t\t\\
static DEVICE_ATTR_RO(_name)

RTL_PON_FACTORY_STRING_ATTR(factory_vendor_id, factory_vendor_id);
RTL_PON_FACTORY_STRING_ATTR(factory_oam_model, factory_oam_model);
RTL_PON_FACTORY_STRING_ATTR(factory_equipment_id, factory_equipment_id);
RTL_PON_FACTORY_STRING_ATTR(factory_hardware_version, factory_hardware_version);
RTL_PON_FACTORY_STRING_ATTR(factory_software_version, factory_software_version);
RTL_PON_FACTORY_STRING_ATTR(factory_omcc_version, factory_omcc_version);
"""

# 2b) 属性组注册
PM_GROUP_OLD = "\t&dev_attr_factory_serial_number.attr,\n"
PM_GROUP_NEW = (
    "\t&dev_attr_factory_serial_number.attr,\n"
    "\t&dev_attr_factory_vendor_id.attr,\n"
    "\t&dev_attr_factory_oam_model.attr,\n"
    "\t&dev_attr_factory_equipment_id.attr,\n"
    "\t&dev_attr_factory_hardware_version.attr,\n"
    "\t&dev_attr_factory_software_version.attr,\n"
    "\t&dev_attr_factory_omcc_version.attr,\n"
)

# 2c) 读取函数通用化（整段替换）
PM_FUNC_OLD = """static int rtl_pon_factory_serial(struct rtl9617c_pon *pon)
{
\tstruct nvmem_cell *cell;
\tsize_t length, index;
\tu8 *buffer;

\tcell = nvmem_cell_get(pon->dev, "pon-serial");
\tif (IS_ERR(cell))
\t\treturn PTR_ERR(cell);
\tbuffer = nvmem_cell_read(cell, &length);
\tnvmem_cell_put(cell);
\tif (IS_ERR(buffer))
\t\treturn PTR_ERR(buffer);
\tfor (index = 0; index < length && index < sizeof(pon->factory_serial_number) - 1; index++) {
\t\tif (buffer[index] < 0x20 || buffer[index] > 0x7e)
\t\t\tbreak;
\t\tpon->factory_serial_number[index] = buffer[index];
\t}
\tpon->factory_serial_number[index] = '\\0';
\tkfree(buffer);
\treturn 0;
}
"""

PM_FUNC_NEW = """static int rtl_pon_factory_string(struct rtl9617c_pon *pon, const char *cell_name,
\t\t\t\t  char *output, size_t capacity)
{
\tstruct nvmem_cell *cell;
\tsize_t length, index;
\tu8 *buffer;

\toutput[0] = '\\0';
\tcell = nvmem_cell_get(pon->dev, cell_name);
\tif (IS_ERR(cell))
\t\treturn PTR_ERR(cell);
\tbuffer = nvmem_cell_read(cell, &length);
\tnvmem_cell_put(cell);
\tif (IS_ERR(buffer))
\t\treturn PTR_ERR(buffer);
\tfor (index = 0; index < length && index < capacity - 1; index++) {
\t\tif (buffer[index] < 0x20 || buffer[index] > 0x7e)
\t\t\tbreak;
\t\toutput[index] = buffer[index];
\t}
\toutput[index] = '\\0';
\tkfree(buffer);
\treturn 0;
}

static void rtl_pon_factory_optional_string(struct rtl9617c_pon *pon,
\t\t\t\t\t    const char *cell_name,
\t\t\t\t\t    char *output, size_t capacity)
{
\tint ret = rtl_pon_factory_string(pon, cell_name, output, capacity);

\tif (ret && ret != -ENOENT && ret != -EINVAL && ret != -EOPNOTSUPP)
\t\tdev_dbg(pon->dev, "factory %s unavailable: %d\\n", cell_name, ret);
}
"""

# 2d) probe 调用
PM_PROBE_OLD = """\tret = rtl_pon_factory_serial(pon);
\tif (ret)
\t\tdev_warn(dev, "factory serial unavailable: %d\\n", ret);
"""

PM_PROBE_NEW = """\tret = rtl_pon_factory_string(pon, "pon-serial", pon->factory_serial_number,
\t\t\t\t     sizeof(pon->factory_serial_number));
\tif (ret == -EPROBE_DEFER)
\t\treturn ret;
\tif (ret)
\t\tdev_warn(dev, "factory serial unavailable: %d\\n", ret);
\trtl_pon_factory_optional_string(pon, "pon-vendor-id", pon->factory_vendor_id,
\t\t\t\t\tsizeof(pon->factory_vendor_id));
\trtl_pon_factory_optional_string(pon, "oam-model", pon->factory_oam_model,
\t\t\t\t\tsizeof(pon->factory_oam_model));
\trtl_pon_factory_optional_string(pon, "equipment-id", pon->factory_equipment_id,
\t\t\t\t\tsizeof(pon->factory_equipment_id));
\trtl_pon_factory_optional_string(pon, "hardware-version", pon->factory_hardware_version,
\t\t\t\t\tsizeof(pon->factory_hardware_version));
\trtl_pon_factory_optional_string(pon, "software-version", pon->factory_software_version,
\t\t\t\t\tsizeof(pon->factory_software_version));
\trtl_pon_factory_optional_string(pon, "omcc-version", pon->factory_omcc_version,
\t\t\t\t\tsizeof(pon->factory_omcc_version));
"""

# ---- 3) DTS ---------------------------------------------------------------
DTS_CELLS_OLD = (
    '\tnvmem-cells = <&epon_mac 0>, <&base_mac 0>, <&pon_sn>;\n'
    '\tnvmem-cell-names = "mac-address", "base-mac", "pon-serial";\n'
)
DTS_CELLS_NEW = (
    '\tnvmem-cells = <&epon_mac 0>, <&base_mac 0>, <&pon_sn>,\n'
    '\t\t      <&pon_vendor_id>, <&oam_model>, <&equipment_id>,\n'
    '\t\t      <&hardware_version>, <&software_version>, <&omcc_version>;\n'
    '\tnvmem-cell-names = "mac-address", "base-mac", "pon-serial",\n'
    '\t\t\t   "pon-vendor-id", "oam-model", "equipment-id",\n'
    '\t\t\t   "hardware-version", "software-version", "omcc-version";\n'
)

# nvmem-layout 里紧随 pon_sn 之后插入的 6 个 cell 节点（缩进由正则捕获）
DTS_NODES = """{i}pon_vendor_id: pon-vendor-id@1050 {{
{i}\treg = <0x1050 0x10>;
{i}}};
{i}oam_model: oam-model@1060 {{
{i}\treg = <0x1060 0x10>;
{i}}};
{i}equipment_id: equipment-id@1070 {{
{i}\treg = <0x1070 0x20>;
{i}}};
{i}hardware_version: hardware-version@1090 {{
{i}\treg = <0x1090 0x20>;
{i}}};
{i}software_version: software-version@10b0 {{
{i}\treg = <0x10b0 0x20>;
{i}}};
{i}omcc_version: omcc-version@10d0 {{
{i}\treg = <0x10d0 0x10>;
{i}}};
"""

DONE_MARK = "factory_vendor_id"


def sub_once(text, old, new, what):
    """精确替换一次；锚点缺失或重复都 fail fast。"""
    n = text.count(old)
    if n == 0:
        raise SystemExit("ERROR: patch anchor not found (%s)" % what)
    if n > 1:
        raise SystemExit("ERROR: patch anchor ambiguous, %d hits (%s)" % (n, what))
    return text.replace(old, new, 1)


def main():
    if len(sys.argv) != 3:
        raise SystemExit("usage: patch-pon-omci-nvmem.py <SRC> <DTS relative path>")
    src = pathlib.Path(sys.argv[1])
    dts = src / sys.argv[2]
    pon_h = src / PON_DIR / "pon.h"
    pon_main = src / PON_DIR / "pon_main.c"
    for p in (dts, pon_h, pon_main):
        if not p.is_file():
            raise SystemExit("ERROR: missing %s" % p)

    # ---- pon.h ----
    s = pon_h.read_text(encoding="utf-8")
    if DONE_MARK not in s:
        s = sub_once(s, PON_H_OLD, PON_H_NEW, "pon.h struct field")
        pon_h.write_text(s, encoding="utf-8", newline="\n")
        print("  patched pon.h: +6 factory string fields")
    else:
        print("  pon.h already patched")

    # ---- pon_main.c ----
    s = pon_main.read_text(encoding="utf-8")
    if DONE_MARK not in s:
        s = sub_once(s, PM_MACRO_OLD, PM_MACRO_NEW, "pon_main.c attr macro")
        s = sub_once(s, PM_GROUP_OLD, PM_GROUP_NEW, "pon_main.c attr group")
        s = sub_once(s, PM_FUNC_OLD, PM_FUNC_NEW, "pon_main.c factory reader")
        s = sub_once(s, PM_PROBE_OLD, PM_PROBE_NEW, "pon_main.c probe call")
        pon_main.write_text(s, encoding="utf-8", newline="\n")
        print("  patched pon_main.c: generic reader + 6 sysfs attrs + probe")
    else:
        print("  pon_main.c already patched")

    # ---- DTS ----
    s = dts.read_text(encoding="utf-8")
    if "pon-vendor-id" not in s:
        s = sub_once(s, DTS_CELLS_OLD, DTS_CELLS_NEW, "DTS pon nvmem-cells")
        m = re.search(
            r"([ \t]+)pon_sn: pon-serial@1020 \{\n[ \t]+reg = <0x1020 0x10>;\n[ \t]+\};\n",
            s,
        )
        if not m:
            raise SystemExit("ERROR: DTS pon_sn node anchor not found")
        indent = m.group(1)
        s = s[: m.end()] + DTS_NODES.format(i=indent) + s[m.end():]
        dts.write_text(s, encoding="utf-8", newline="\n")
        print("  patched %s: +6 nvmem cells +6 cell nodes" % dts.name)
    else:
        print("  %s already patched" % dts.name)

    # ---- 结果校验 ----
    s = pon_main.read_text(encoding="utf-8")
    for name in ("factory_vendor_id", "factory_oam_model", "factory_equipment_id",
                 "factory_hardware_version", "factory_software_version",
                 "factory_omcc_version"):
        if name not in s:
            raise SystemExit("ERROR: pon_main.c missing %s" % name)
    if "rtl_pon_factory_serial(" in s:
        raise SystemExit("ERROR: old rtl_pon_factory_serial() still referenced")
    s = dts.read_text(encoding="utf-8")
    for cell in ("pon-vendor-id", "oam-model", "equipment-id",
                 "hardware-version", "software-version", "omcc-version"):
        if cell not in s:
            raise SystemExit("ERROR: DTS missing cell %s" % cell)
    print("  verified: 6 OMCI factory cells in driver + DT")


if __name__ == "__main__":
    main()
