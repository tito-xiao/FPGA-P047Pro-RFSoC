"""Materialize the J22 CW project using the matching board design and A53 runtime."""
import argparse
from pathlib import Path
import shutil
import sys

here = Path(__file__).resolve().parent
repo = here.parents[1]
sys.path.insert(0, str(repo))
from afdm_lab.project_docs import project_manual

tests = repo.parent / "07.test"
reference = tests / "ofdm_5200"
src = reference / "ofdm_5200.srcs"


def prepare(out):
    dst = out / "design"
    out.mkdir(exist_ok=False)
    for sub in ("sources_1/new", "sources_1/bd/system", "constrs_1/new"):
        shutil.copytree(src / sub, dst / sub)
    bd = dst / "sources_1/bd/system"
    for path in [bd / "system.bd", *bd.rglob("*.xci")]:
        content = path.read_text(encoding="utf-8")
        for layout in ("PZ_RF47DR.gen/", "ofdm_5200.gen/"):
            content = content.replace(layout, "tone_5200.gen/")
        path.write_text(content, encoding="utf-8")
    rtl = dst / "sources_1/new"
    top = rtl / "rfsoc_top.v"
    header, tail = top.read_text(encoding="utf-8").split("// The vendor Vitis ELF writes mode 1,", 1)
    assert "p047_ofdm_replay #" in tail
    header = header.replace(".fw_ver           (         )", ".fw_ver           (32'h43573532)")
    assert "32'h43573532" in header
    header = header.replace("reg  [C_NUM_CHNL*128-1:0] dac_tdata;", "wire [C_NUM_CHNL*128-1:0] dac_tdata;")
    top.write_text(header + """// Four interleaved I/Q pairs feed DAC tile 1 block 0 (J22).
wire [127:0] tone_word;
tone_source tx (
    .ps_clk(fclk_100m), .data_clk(data_clk),
    .enable(fclk_reset0 && config_done && mtime_start && rf_mode == 4'd1),
    .ready(s10_axis_tready), .data(tone_word)
);
assign dac_tdata = {640'b0, tone_word, 256'b0};
assign led = mtime_start && config_done;
endmodule
""", encoding="utf-8")
    shutil.copy2(here / "tone_source.v", rtl)
    for name in ("project.tcl", "tb_tone_source.sv", "control.tcl"):
        shutil.copy2(here / name, out)
    (out / "README.md").write_bytes(project_manual(repo, "hardware/tone_5200/README.md"))
    controls = out / "vivado_tx"
    controls.mkdir()
    shutil.copy2(here / "action.tcl", controls)
    for action in ("configure", "start", "stop", "status"):
        (controls / (action + ".tcl")).write_text(
            "source [file join [file dirname [info script]] action.tcl]\n" +
            "tone_action " + action + "\n", encoding="ascii")
    for name, target in (("sdk/rf52/export/rf52/sw/rf52/boot/fsbl.elf", "fsbl.elf"),
                         ("ofdm_5200.elf", "rf_init.elf"), ("status.addr", "status.addr")):
        shutil.copy2(reference / name, out / target)

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=tests / "tone_5200",
                        help="New directory for the independent Vivado project")
    prepare(parser.parse_args().out.resolve())
