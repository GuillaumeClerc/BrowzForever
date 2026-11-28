"""Browz Forever Companion : prépare la fabrication de l'exe (lancé par « Construire l'exe.bat »).
  - browz.ico / browz.png : icône de la banque mobile, comme l'addon (téléchargée une seule fois, il faut Pillow) ;
  - version_info.txt : nom « Browz Forever Companion » et numéro de version affichés par Windows."""
import io
import os
import re
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ICON_URL = "https://wow.zamimg.com/images/wow/icons/large/achievement_guildperk_mobilebanking.jpg"


def icons():
    if os.path.exists(os.path.join(HERE, "browz.ico")) and os.path.exists(os.path.join(HERE, "browz.png")):
        return
    from PIL import Image
    req = urllib.request.Request(ICON_URL, headers={"User-Agent": "BrowzClient"})
    with urllib.request.urlopen(req, timeout=30) as r:
        im = Image.open(io.BytesIO(r.read())).convert("RGBA")
    im = im.crop((3, 3, im.width - 3, im.height - 3))          # sans le liseré
    im.resize((256, 256), Image.LANCZOS).save(os.path.join(HERE, "browz.ico"), sizes=[
        (16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
    im.resize((48, 48), Image.LANCZOS).save(os.path.join(HERE, "browz.png"))
    print("Icônes écrites : browz.ico, browz.png")


def version_file():
    with open(os.path.join(HERE, "browz_client.py"), encoding="utf-8") as f:
        v = int(re.search(r"^CLIENT_VERSION = (\d+)", f.read(), re.M).group(1))
    txt = """VSVersionInfo(
  ffi=FixedFileInfo(filevers=(%(v)d, 0, 0, 0), prodvers=(%(v)d, 0, 0, 0), mask=0x3f, flags=0x0, OS=0x40004,
                    fileType=0x1, subtype=0x0, date=(0, 0)),
  kids=[
    StringFileInfo([StringTable('040C04B0', [
      StringStruct('CompanyName', 'Bellock (Guillaume Clerc)'),
      StringStruct('FileDescription', 'Browz Forever Companion'),
      StringStruct('FileVersion', '%(v)d'),
      StringStruct('InternalName', 'BrowzClient'),
      StringStruct('OriginalFilename', 'BrowzClient.exe'),
      StringStruct('ProductName', 'Browz Forever Companion'),
      StringStruct('ProductVersion', '%(v)d')])]),
    VarFileInfo([VarStruct('Translation', [0x040C, 1200])])
  ]
)
""" % {"v": v}
    with open(os.path.join(HERE, "version_info.txt"), "w", encoding="utf-8") as f:
        f.write(txt)
    print("Browz Forever Companion v%d" % v)


if __name__ == "__main__":
    icons()
    version_file()
