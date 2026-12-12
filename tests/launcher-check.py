#!/usr/bin/env python3
"""Check launcher arguments before qmlscene reads them. No display is needed."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as temp:
    directory = Path(temp)
    launcher = directory / "loopframe"
    subprocess.run(["cc", "-std=c11", "-Wall", "-Wextra", "-Werror", str(root / "native/launcher.c"),
                    "-o", str(launcher)], check=True)
    qmlscene = directory / "qmlscene"
    qmlscene.write_text('#!/usr/bin/env python3\nimport os,sys,json\n'
                        'print(json.dumps([sys.argv[1:], os.environ.get("GST_PLUGIN_FEATURE_RANK")]))\n')
    qmlscene.chmod(0o755)
    env = dict(os.environ, PATH=str(directory) + os.pathsep + os.environ["PATH"])
    for key in ("QT_MULTIMEDIA_PREFERRED_PLUGINS", "GST_PLUGIN_FEATURE_RANK"):
        env.pop(key, None)
    base_args = ["-I", "qml", "qml/Main.qml"]
    def launch(*args):
        return json.loads(subprocess.check_output([str(launcher), *args], env=env))
    assert launch() == [base_args, None]
    assert launch("file:///example.qml") == [base_args, None]
    assert launch("--another-option") == [base_args, None]
    link = "https://www.tiktok.com/@viewer/video/6718335390845095173?q=a%20b&lang=en"
    assert launch(link, "file:///example.qml") == [base_args + ["--loopframe-url=" + link], None]
    env.update(QT_MULTIMEDIA_PREFERRED_PLUGINS="gstreamermediaplayer", GST_PLUGIN_FEATURE_RANK="decoder:MAX")
    assert launch(link) == [base_args + ["--gstreamer", "--loopframe-url=" + link], "decoder:MAX,libde265dec:NONE"]
print("Launcher argument and media-backend checks passed.")
