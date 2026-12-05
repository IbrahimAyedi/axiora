import io
from PIL import Image, ImageOps, UnidentifiedImageError


class ImageValidationError(ValueError):
    pass


def prepare_image(raw, max_bytes=12 * 1024 * 1024, max_pixels=25_000_000, max_dimension=2400):
    if not raw or len(raw) > max_bytes:
        raise ImageValidationError("Image is empty or exceeds the upload limit.")
    try:
        with Image.open(io.BytesIO(raw)) as source:
            source.load()
            image = ImageOps.exif_transpose(source).convert("RGB")
    except (UnidentifiedImageError, OSError, ValueError) as exc:
        raise ImageValidationError("Image format is unsupported or damaged.") from exc
    if image.width * image.height > max_pixels:
        raise ImageValidationError("Image dimensions exceed the safety limit.")
    if image.width < 320 or image.height < 200:
        raise ImageValidationError("Image resolution is too low for document extraction.")
    image.thumbnail((max_dimension, max_dimension), Image.Resampling.LANCZOS)
    output = io.BytesIO()
    image.save(output, format="JPEG", quality=92, optimize=True)
    return output.getvalue(), "image/jpeg", image.size
