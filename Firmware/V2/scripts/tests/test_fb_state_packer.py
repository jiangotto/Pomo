"""Compare framebuffer packer valid transfers against the pre-optimization behavior."""
from pathlib import Path
import subprocess


def main():
    scripts = Path(__file__).resolve().parent
    repo = scripts.parents[3]
    src = scripts.parents[1] / "src"
    out = repo / "tmp/fb_state_packer_sim"
    out.mkdir(parents=True, exist_ok=True)
    tools = Path("D:/modeltech64_2020.4/win64")
    reference = subprocess.check_output(
        ["git", "show", "062a5c5:Firmware/V2/src/fb_state_packer.v"], cwd=repo
    ).decode("utf-8").replace("module fb_state_packer (", "module fb_packer_reference (", 1)
    (out / "packer_reference.v").write_text(reference, encoding="utf-8")

    def run(tool, arguments, logfile):
        result = subprocess.run([str(tools / (tool + ".exe")), *map(str, arguments)],
                                cwd=out, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        log = result.stdout.decode("utf-8", errors="replace")
        (out / logfile).write_text(log, encoding="utf-8")
        if result.returncode:
            raise RuntimeError(log)
        return log

    if not (out / "work").exists():
        run("vlib", ["work"], "vlib.log")
    run("vlog", ["-sv", "+incdir+" + str(src), src / "fb_state_packer.v", out / "packer_reference.v",
                 scripts / "test_fb_state_packer.sv"], "compile.log")
    for top, marker in (("test_packer_opt", "PACKER_OPT_PASS"),):
        log = run("vsim", ["-c", "-onfinish", "exit", "work." + top,
                           "-do", "onbreak {quit -code 1}; run -all; quit -f"], top + ".log")
        if marker not in log:
            raise RuntimeError(log)
        print(next(line.strip() for line in log.splitlines() if marker in line), flush=True)


if __name__ == "__main__":
    main()
