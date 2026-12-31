# Browser-viewable MIME types shared by browser modules for
# xdg.mimeApps.associations.added. Explicit types (no trailing `*` globs) are
# used so Home Manager merges contributions from multiple browsers instead of
# letting exact keys overwrite glob entries.
{lib, ...}: let
  browserViewableMimeTypes = [
    # Web and URL schemes
    "x-scheme-handler/http"
    "x-scheme-handler/https"
    "text/html"
    "application/xhtml+xml"

    # Plain text, structured data, and documents
    "text/plain"
    "text/markdown"
    "application/json"
    "text/csv"
    "text/xml"
    "application/xml"
    "application/pdf"
    "text/javascript"
    "application/javascript"
    "text/css"
    "application/yaml"
    "text/yaml"

    # Common browser-renderable images
    "image/png"
    "image/jpeg"
    "image/gif"
    "image/webp"
    "image/svg+xml"
    "image/avif"
    "image/apng"
    "image/bmp"
    "image/x-icon"
    "image/vnd.microsoft.icon"

    # Common browser-playable audio
    "audio/mpeg"
    "audio/ogg"
    "audio/wav"
    "audio/x-wav"
    "audio/webm"
    "audio/flac"
    "audio/aac"
    "audio/mp4"
    "audio/opus"

    # Common browser-playable video
    "video/mp4"
    "video/webm"
    "video/ogg"
    "video/x-matroska"
    "video/quicktime"
  ];
in {
  inherit browserViewableMimeTypes;

  mkBrowserMimeAssociations = desktopEntry:
    lib.genAttrs browserViewableMimeTypes (_: [desktopEntry]);
}
