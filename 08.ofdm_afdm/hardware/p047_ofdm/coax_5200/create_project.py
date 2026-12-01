"""Create a separate Vivado project from the proven J22-to-J14 OFDM source set."""
import argparse
import json
import shutil
import sys
from pathlib import Path


here = Path(__file__).resolve().parent
repo = here.parents[2]
sys.path.insert(0, str(repo))
from afdm_lab.project_docs import project_manual
from afdm_lab.vivado_project import copy_project_sources


def install_tools(out):
    for filename in ("rf_defaults.tcl", "configure.ps1", "capture.tcl", "view_rx.tcl", "rx_iq.wcfg",
                     "show_rx_spectrum.m", "test_loopback.ps1", "check_capture.py",
                     "export_bsp.tcl", "build_bsp.ps1"):
        shutil.copy2(here / filename, out / filename)
    (out / "README.md").write_bytes(project_manual(repo, "hardware/p047_ofdm/coax_5200/README.md"))
    shutil.copy2(here.parent / "configure_5200_muted.tcl", out / "control.tcl")
    shutil.copytree(here / "vivado_tx", out / "vivado_tx", dirs_exist_ok=True)
    metadata = json.loads((out / "tx.json").read_text(encoding="utf-8"))
    metadata.update(rf_center_mhz=5200, capture_tag=0x52, dac_rate_msps=5898.24, adc_rate_msps=4915.2)
    (out / "tx.json").write_text(json.dumps(metadata, indent=2) + "\n", encoding="utf-8")


def create(out):
    reference = repo.parent / "07.test/ofdm_1000"
    original = reference / "ofdm_1000.xpr"
    sources = original.with_suffix(".srcs")
    top_relative = Path("sources_1/new/rfsoc_top.v")
    top = (sources / top_relative).read_text(encoding="utf-8")
    marker = "assign ofdm_probe_flags = {8'b0,"
    if top.count(marker) != 1:
        raise ValueError("Unrecognized OFDM top-level probe mapping")
    out.mkdir(parents=True, exist_ok=False)
    name = "ofdm_5200"
    xpr = out / (name + ".xpr")
    copy_project_sources(original, xpr)
    destination = xpr.with_suffix(".srcs")
    (destination / top_relative).write_text(top.replace(marker, "assign ofdm_probe_flags = {8'h52,"), encoding="utf-8")
    for source in ("p047_ofdm_replay.v", "p047_ofdm_rx.v", "tb_p047_ofdm_rx.sv",
                   "ofdm_tx.mem", "ofdm_expected.mem", "tx.json"):
        shutil.copy2(reference / source, out / source)
    shutil.copy2(here.parent / "build.tcl", out / "build.tcl")
    install_tools(out)
    print(xpr)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=repo.parent / "07.test/ofdm_5200")
    create(parser.parse_args().out.resolve())
