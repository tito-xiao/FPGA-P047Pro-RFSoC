"""Build the muted 5.2 GHz A53 application against the P047Pro standalone BSP."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import tempfile


here = Path(__file__).resolve().parent
repo = here.parents[1]
vendor = repo.parent / "05.code/4_RF/4_RF/2_PZ_RF47DR/Vitis"
default_out = repo / "artifacts/p047_ofdm_07test_20261126/profile_5200"


def build(out, vitis, coax=False, bsp=None):
    tools = vitis / "gnu/aarch64/nt/aarch64-none/bin"
    gcc = tools / "aarch64-none-elf-gcc.exe"
    if bsp is None:
        if coax:
            bsp = out / "sdk/rf52/export/rf52/sw/rf52/standalone_domain"
        else:
            bsp = vendor / "rfsoc_top/export/rfsoc_top/sw/rfsoc_top/standalone_psu_cortexa53_0"
    if not (bsp / "bsplib/lib/libxil.a").is_file():
        raise FileNotFoundError(f"Build the standalone A53 BSP first: {bsp}")
    source = vendor / "PZ_RF/src"
    support = vendor / "PZ_RF/Debug/src"
    original = (source / "main.c").read_text(encoding="utf-8")
    entry = "int main(void)\n{"
    tail = '\tprintf("initial successful!\\n");'
    if original.count(entry) != 1 or original.count(tail) != 1:
        raise ValueError("Unexpected vendor application layout")
    before, after = original.split(tail)
    gate_on = re.compile(r"AXI_REG_WRITE\(axi_lite_addr,\s*1\s*\*\s*4,\s*1\s*\)")
    if gate_on.search(before) or len(gate_on.findall(after)) != 1:
        raise ValueError("Unexpected transmit gate sequence in vendor application")
    before = before.replace(entry, "int p047_configure_5200(XRFdc *rf);\n\n" + entry +
                            "\n\tAXI_REG_WRITE(axi_lite_addr, 4, 0);"
                            "\n\tAXI_REG_WRITE(axi_lite_addr, 28, 0);")
    main = before + "\tgpio_set_value(LMK_SYNC, 1);\n\treturn p047_configure_5200(&RFdcInstPtr);\n}\n"
    profile_files = [here / "profile_5200.c"]
    if coax:
        # Keep the board-specific LMK, RFDC reset and analog-input setup.
        # The vendor sample-rate routine assumes equal ADC and DAC clocks.
        marker = "\tuint32_t val_out;"
        if before.count(marker) != 1:
            raise ValueError("Unexpected vendor RFDC initialization")
        main = before.split(marker)[0] + """
    AXI_REG_WRITE(axi_lite_addr, 0x08, 0);
    AXI_REG_WRITE(axi_lite_addr, 0x10, 61440000);
    AXI_REG_WRITE(axi_lite_addr, 0x14, 512);
    AXI_REG_WRITE(axi_lite_addr, 0x18, 1);
    gpio_set_value(LMK_SYNC, 1);
    return p047_configure_5200(&RFdcInstPtr);
}
"""
        profile_files.append(here / "coax_5200/rx_profile.c")
    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out) as tmp_name:
        tmp = Path(tmp_name)
        (tmp / "main.c").write_text(main, encoding="utf-8")
        common = [gcc, "-Wall", "-O0", "-g3", "-D__BAREMETAL__",
                  "-I", source, "-I", bsp / "bspinclude/include"]
        if coax:
            common.append("-DP047_COAX_5200")
        for cfile in [tmp / "main.c", *profile_files]:
            subprocess.run([*common, "-Werror=implicit-function-declaration", "-c", cfile,
                            "-o", tmp / (cfile.stem + ".o")], check=True)
        objects = [support / (stem + ".o") for stem in (
            "clkwiz", "gps_read", "platform", "platform_drivers", "rfsoc_cfg",
            "spi_ctrl", "xadc", "xrfdc_dcp")]
        elf = tmp / ("ofdm_5200.elf" if coax else "p047_ofdm_5200_muted.elf")
        link_map = tmp / "firmware.map"
        subprocess.run([gcc, "-T", source / "lscript.ld", "-L", bsp / "bsplib/lib",
                        "-Xlinker", "-Map", "-Xlinker", link_map,
                        tmp / "main.o", *[tmp / (src.stem + ".o") for src in profile_files], *objects,
                        "-Wl,--start-group", "-lxil", "-lmetal", "-lm", "-lgcc", "-lc",
                        "-Wl,--end-group", "-o", elf], check=True)
        symbols = link_map.read_text(encoding="utf-8", errors="replace")
        address = re.search(r"^\s*(0x[0-9a-fA-F]+)[ \t]+p047_5200_status$", symbols, re.M)
        if not address:
            raise ValueError("Missing configuration status symbol in the linked ELF")
        addr_file = tmp / "status.addr"
        addr_file.write_text(address[1] + "\n", encoding="ascii")
        os.replace(elf, out / elf.name)
        os.replace(addr_file, out / addr_file.name)
    print(out / elf.name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--vitis", type=Path, default=Path("D:/XIAO/Software/Xilinx/Vitis/2023.1"))
    parser.add_argument("--out", type=Path)
    parser.add_argument("--coax", action="store_true", help="Configure both J22 and J14 for 5.2 GHz")
    parser.add_argument("--bsp", type=Path, help="Exported standalone A53 domain for this XSA")
    args = parser.parse_args()
    out = args.out or (repo.parent / "07.test/ofdm_5200" if args.coax else default_out)
    build(out.resolve(), args.vitis, args.coax, args.bsp)
