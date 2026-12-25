"""Keep failing prove summaries visible in GitHub check annotations."""
import argparse
import glob
import re
import subprocess
import sys

parser = argparse.ArgumentParser()
parser.add_argument('--dpi', type=int)
parser.add_argument('tests', nargs='*')
args = parser.parse_args()
xvfb = ['xvfb-run', '-a']
if args.dpi:
    xvfb += ['-s', f'-screen 0 1280x1024x24 -dpi {args.dpi}']
result = subprocess.run([*xvfb, "prove", "-I.", "-Ilib", *(args.tests or sorted(glob.glob("t/*.t")))],
                        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
print(result.stdout, end="")
if result.returncode:
    text = result.stdout
    summary = text[text.rfind("Test Summary Report"):] if "Test Summary Report" in text else text[-6000:]
    diagnostics = "\n".join(line for line in text.splitlines()
                            if line.startswith("#") or re.search(r"Can't|Undefined|Tk::Error|aborted|Died| at t/", line))
    summary = (diagnostics[-10000:] + "\n" + summary)[-14000:]
    summary = summary.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
    print("::error title=Perl test failure summary::" + summary)
sys.exit(result.returncode)
