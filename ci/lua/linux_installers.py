"""Create disposable Linux installer trees from the exact OSPX payloads."""
from datetime import date
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile


def unpack(package, dest):
    with zipfile.ZipFile(package) as outer, zipfile.ZipFile(io.BytesIO(outer.read("content.zip"))) as inner:
        for name in inner.namelist():
            if name.startswith("/") or ".." in Path(name).parts or "\\" in name:
                raise ValueError("Unsafe OSPX path")
            if not name.startswith("tests/"):
                inner.extract(name, dest)


def verify_payload(app, installed, kind):
    for relative in ("usr/bin/oint", "usr/lib/oint/bin/oscript"):
        target = installed / relative
        if not target.is_file() or not os.access(target, os.X_OK):
            raise ValueError(f"{kind} missing executable: {relative}")
    # Desktop metadata is specific to AppImage. Compare the shared runtime,
    # launcher and OSPX payloads in all three distributions.
    for directory in ("usr/bin", "usr/lib/oint/bin", "usr/share/oint"):
        for file in (app / directory).rglob("*"):
            if file.is_file():
                relative = file.relative_to(app)
                dest = installed / relative
                if not dest.is_file() or dest.read_bytes() != file.read_bytes():
                    raise ValueError(f"{kind} payload differs: {relative}")


def build(folder, lang):
    cfg = json.loads(Path("ci/config.json").read_text(encoding="utf-8-sig"))
    settings = json.loads(Path("ci/config_global.json").read_text(encoding="utf-8-sig"))
    version = cfg["primary"]["value"]["version"]["value"]
    locale = cfg["localization"]["value"]["langsVars"]["value"][lang]["value"]
    maintainer = settings["packaging"]["value"]["maintainer"]["value"]
    templates = Path("service/templates")
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        tree = root / "ci/installer_set"
        shutil.copytree("ci/installer_set", tree)
        base = tree / "share/oint"
        for name in ("oint", "oint-cli"):
            target = base / "lib" / name
            unpack(folder / (name + ".ospx"), target)
            if (base / ".versionhash").read_bytes() != (target / ".versionhash").read_bytes():
                raise ValueError("Installer version differs from " + name)
        engine = root / "engine"
        shutil.copytree("/opt/opi/engine/linux", engine)
        shutil.copyfile("service/oscript.cfg", engine / "oscript.cfg")
        (engine / "oscript").chmod(0o755)
        (tree / "bin/oint").chmod(0o755)
        work = root / "packages"
        work.mkdir()
        for file in ("postinst.sh", "postrm.sh"):
            (work / file).write_text((templates / file).read_text(encoding="utf-8-sig"))
        shutil.copyfile(locale["packageDescriptionSrc"]["value"], work / f"description_{lang}.txt")
        for kind in ("deb", "rpm"):
            # fpm copies the directory itself unless the source ends in a slash.
            script = (templates / f"build{kind}.sh").read_text(encoding="utf-8-sig")
            for i, val in enumerate((version, lang, locale["docsUrl"]["value"], maintainer, str(engine) + "/"), 1):
                script = script.replace("%" + str(i), val)
            subprocess.run(["bash", "-ec", script], cwd=work, check=True)
            package, = work.glob("*." + kind)
            shutil.move(package, folder / ("library." + kind))
        app = root / "AppDir"
        app.mkdir()
        tree.rename(app / "usr")
        (app / "usr/lib/oint").mkdir(parents=True, exist_ok=True)
        engine.rename(app / "usr/lib/oint/bin")
        (app / "AppRun").write_text('#!/bin/bash\nHERE=$(dirname "$(readlink -f "$0")")\nexec "$HERE/usr/lib/oint/bin/oscript" "$HERE/usr/share/oint/lib/oint-cli/core/Classes/app.os" "$@"\n')
        (app / "AppRun").chmod(0o755)
        for path in ("applications/dev.openintegrations.oint.desktop","pixmaps/dev.openintegrations.oint.png"):
            shutil.copy(app / "usr/share" / path, app)
        meta = app / "usr/share/metainfo"
        meta.mkdir(exist_ok=True)
        template = (templates / f"oint_{lang}.appdata.xml").read_text(encoding="utf-8-sig")
        (meta / "dev.openintegrations.oint.appdata.xml").write_text(template.replace("%1",version).replace("%2",date.today().isoformat()))
        subprocess.run(["appimagetool", "--runtime-file", "/opt/opi/appimage-runtime", str(app), str(folder / "library.AppImage")], check=True,
                       env=dict(os.environ, ARCH="x86_64", APPIMAGE_EXTRACT_AND_RUN="1"))
        # Compare installed bytes, including all native ZIPs, before handing off to GitLab.
        for kind in ("deb", "rpm", "AppImage"):
            with tempfile.TemporaryDirectory() as directory:
                src = (folder / ("library." + kind)).resolve()
                installed = Path(directory)
                if kind == "deb":
                    subprocess.run(["dpkg-deb", "-x", src, installed], check=True)
                elif kind == "rpm":
                    subprocess.run(["bash", "-o", "pipefail", "-ec",
                                    'rpm2cpio "$1" | cpio --quiet --no-absolute-filenames -id', "rpm", src],
                                   cwd=installed, check=True)
                else:
                    subprocess.run([src, "--appimage-extract"], cwd=installed, stdout=subprocess.DEVNULL, check=True)
                    installed = installed / "squashfs-root"
                verify_payload(app, installed, kind)
                # Run the engine and CLI extracted from this specific package.
                subprocess.run(["usr/lib/oint/bin/oscript", "usr/share/oint/lib/oint-cli/core/Classes/app.os"],
                               cwd=installed, check=True, timeout=60, stdout=subprocess.DEVNULL,
                               env={k: os.environ[k] for k in ("HOME", "LANG", "PATH")})
                print("Verified installer payload and CLI startup", kind)
