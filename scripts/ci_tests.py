"""Keep failing prove summaries visible in GitHub check annotations."""
import glob
import subprocess
import sys

result = subprocess.run(["xvfb-run", "-a", "prove", "-I.", "-Ilib", *sorted(glob.glob("t/*.t"))],
                        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
print(result.stdout, end="")
if result.returncode:
    text = result.stdout
    summary = text[text.rfind("Test Summary Report"):] if "Test Summary Report" in text else text[-6000:]
    summary = summary[-6000:].replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
    print("::error title=Perl test failure summary::" + summary)
sys.exit(result.returncode)
