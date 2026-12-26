"""Makes the small pictures in pictures/. Needs Pillow. Each hides the word SECRET."""

from pathlib import Path

from PIL import Image
from PIL.PngImagePlugin import PngInfo

FOLDER = Path(__file__).parent / "pictures"
XMP = b"<x:xmpmeta xmlns:x='adobe:ns:meta/'>SECRET</x:xmpmeta>"


def picture(mode="RGB"):
    image = Image.new("RGB", (48, 32))
    image.putdata([(x * 5, y * 7, (x * y) % 256) for y in range(32) for x in range(48)])
    return image.convert(mode)


def notes(orientation=1):
    exif = Image.Exif()
    exif[0x010F] = "SECRET camera"
    exif[0x0112] = orientation
    exif.get_ifd(0x8825)[1] = "SECRET place"
    return exif


def main():
    FOLDER.mkdir(exist_ok=True)
    photo = picture()
    photo.save(FOLDER / "plain.jpg", exif=notes(), comment="SECRET", xmp=XMP)
    photo.save(
        FOLDER / "sideways.jpg", exif=notes(6), progressive=True, restart_marker_rows=1
    )
    with open(FOLDER / "sideways.jpg", "ab") as file:
        file.write(b"SECRET video clip")

    info = PngInfo()
    info.add_text("Comment", "SECRET")
    info.add_itxt("XML:com.adobe.xmp", XMP.decode())
    picture("RGBA").save(FOLDER / "notes.png", pnginfo=info, exif=notes())

    photo.save(FOLDER / "lossy.webp", exif=notes(), xmp=XMP)
    photo.save(FOLDER / "lossless.webp", lossless=True)
    frames = [picture("P"), picture("L").convert("P")]
    frames[0].save(
        FOLDER / "moving.gif",
        save_all=True,
        append_images=frames[1:],
        loop=0,
        duration=100,
        comment="SECRET",
    )


if __name__ == "__main__":
    main()
