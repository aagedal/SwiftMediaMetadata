# SwiftMediaMetadata 3.1.5 release checklist

- [x] Accept JPEG APP1 `"Exif\0\0"`-prefixed, full-APP1-prefixed, and
  ISOBMFF-offset-prefixed WebP `EXIF` chunks (as well as empty `"Exif\0\0"` and
  all-zero placeholder chunks) when reading WebP EXIF and extracting thumbnails,
  while continuing to write spec-compliant bare-TIFF `EXIF` chunks.
- [x] Added regression unit tests covering prefixed, bare-TIFF, odd-padded,
  empty-placeholder, and malformed WebP `EXIF` chunks, plus GPS write/export
  round trips.
- [x] Set CLI version, README and changelog to 3.1.5.
- [x] Run complete release preflight on the final release tree.
- [ ] Merge the reviewed release changes into `main` before tagging. The release
  workflow rejects tags whose commits are not in `main`'s history.
- [ ] Publish the semantic-version tag and verify CI release checks.
- [ ] Resolve and pin the downstream application from a fresh package cache.

Historical local library/CLI tests do not replace final-tree release validation.
