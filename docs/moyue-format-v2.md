# Moyue Package Format 2

`.moyue` is a UTF-8 ZIP archive with a required `meta.json` at the archive root,
a `docs/` directory for document payloads, and a content-addressed `blobs/` pool
for deduplicated resources. Paths always use `/`, are relative to the archive
root, and must not contain `..`, absolute paths, drive letters, or symbolic
links.

Version 2 readers **strictly require `format_version: 2`** and do not accept
legacy v1 `.moyue` archives. Generic `.zip` archives without Moyue metadata
continue to be imported through the standard generic archive path.

## Archive Layout & Tiered ZIP Compression

```text
notebook.moyue (ZIP)
├── meta.json                  # Deflate
├── docs/
│   ├── d1.md                  # Deflate
│   ├── d2.html                # Deflate
│   ├── d3.epub                # STORE
│   └── d4.txt                 # Deflate
└── blobs/
    ├── <sha256>.webp          # STORE (CompressionType.none)
    └── <sha256>.css           # Deflate
```

- **Text entries** (`meta.json`, `.md`, `.html`, `.htm`, `.txt`, `.css`, `.js`, `.svg`,
  `.bmp`, `.ico`) are compressed with ZIP Deflate.
- **EPUB books** use ZIP STORE because the book already contains a compressed
  archive. Both EPUB and TXT keep their original bytes. The importer rebuilds
  the book index from those bytes, including the EPUB cover and chapters.
- **Pre-compressed media** (`.webp`, `.jpg`, `.jpeg`, `.png`, `.gif`, `.avif`,
  `.heic`, `.heif`, and the audio and video formats listed below) are stored with
  ZIP STORE (`CompressionType.none`) to avoid redundant CPU work during export
  and import.

## Required `meta.json`

```json
{
  "format": "moyue",
  "format_version": 2,
  "display_name": "Example notebook",
  "marker": "user-folder",
  "single": false,
  "primary_document_id": "d1",
  "folders": [
    "Algorithms",
    "Algorithms/Graphs"
  ],
  "documents": [
    {
      "id": "d1",
      "archive_path": "docs/d1.md",
      "logical_path": "Algorithms/index.md",
      "kind": "markdown",
      "sha256": "lowercase-hex-sha256",
      "created_at": 1733500000000,
      "edited_at": 1733580000000,
      "origin": "created",
      "source_url": null
    }
  ],
  "blobs": {
    "a1b2c3...": {
      "archive_path": "blobs/a1b2c3....webp",
      "mime_type": "image/webp",
      "size": 184320,
      "optimized": true,
      "compression_quality": 75
    }
  },
  "resources": [
    {
      "document_id": "d1",
      "path": "images/cover.webp",
      "blob": "a1b2c3..."
    }
  ]
}
```

## Rules

- `format` must be `moyue`.
- `format_version` must be integer `2`. Older major versions (including v1) are
  rejected.
- `display_name` is the package or folder name shown to users.
- `marker` preserves folder semantics (e.g., `user-folder`, `imported`,
  `shared-subfolder`).
- `single=true` indicates a standalone single-document package; `single=false`
  indicates a multi-document or folder package.
- `primary_document_id` must match an entry in `documents[].id` when provided.
- `folders[]` is an optional list of explicit nested subfolder logical paths
  (including empty subfolders), restored on import.
- `documents[]` must be non-empty. Each entry requires:
  - `id`: package-local unique document identifier (e.g., `d1`, `d2`).
  - `archive_path`: safe archive path under `docs/` pointing to an existing file.
  - `logical_path`: visible relative path (allows duplicate names in the same
    folder because physical files live under distinct `archive_path`s).
  - `kind`: `markdown`, `html`, `epub`, or `txt`.
  - Optional metadata preserved across export/import: `sha256`, `created_at`
    (epoch ms), `edited_at` (epoch ms), `origin` (`created` | `imported`),
    `source_url`.
- `blobs{}` is a SHA-256 keyed map of deduplicated physical resource files in
  `blobs/`. Each unique content hash is stored at most once in the archive.
  - `archive_path`: safe path inside the archive (validated even if missing).
  - `mime_type`: resource MIME type.
  - `size`: uncompressed byte length.
  - `optimized`: boolean indicating the image has actually been compressed by
    Moyue (`true` only when compressed; `false` for untouched originals);
    importers skip redundant lossy re-compression when `true`.
  - `compression_quality`: optional integer (`90`, `75`, or `60`) recording the
    actual quality preset used when `optimized` is `true`.
- `resources[]` binds a blob hash to a document-relative `path` (when
  `document_id` is non-null) or folder-relative `path` (when `document_id` is
  null).
  - Missing optional blob files are tolerated: their metadata is not inserted
    into the resource index and readers display a missing-resource placeholder.
    All declared paths are still strictly validated against traversal.
  - Missing document files or a missing primary document remain import errors.
- A package must contain at least two files including `meta.json`.
- Only a `.moyue` package can include `.epub` and `.txt` entries directly
  under `docs/`. The ordinary ZIP importer keeps its existing file type rules.
- Allowed archive file extensions: `meta.json`, `.md`, `.html`, `.htm`, `.css`,
  `.js`, images (`png`, `jpg`, `jpeg`, `gif`, `webp`, `svg`, `avif`, `heic`,
  `heif`, `bmp`, `ico`), audio (`mp3`, `m4a`, `aac`, `wav`, `flac`, `ogg`,
  `oga`, `opus`), and video (`mp4`, `webm`, `mov`, `m4v`, `ogv`).
- Unknown fields are ignored for forward compatibility within v2.

## Referencing media

Keep the document and its attachments together when importing a ZIP. For
example, an archive containing `notes.md`, `media/song.mp3`, `media/clip.mp4`
and `images/cover.jpg` can use these references in `notes.md`:

```markdown
![Song](media/song.mp3)

<video controls poster="images/cover.jpg">
  <source src="media/clip.mp4" type="video/mp4">
</video>

[Watch separately](media/clip.mp4)
```

Markdown and native HTML use tap-to-play controls. Direct media links open
a player sheet. HTTP(S) sources are streamed and remain external on export.
Offline media use the existing relative resource paths and blob records.
The archive limits still apply, including 64 MiB per file.

## Import Transaction & Local CAS Deduplication

1. Moyue validates all paths, limits, and `meta.json` v2 structure.
2. For image blobs:
   - If the target `blobs/<sha256>.<ext>` already exists in the local CAS pool,
     Moyue reuses it with **zero disk write and zero re-compression**.
   - If new and `optimized: true`, Moyue writes it directly to local `blobs/`
     without re-compressing.
   - If new and `optimized: false`, Moyue applies the user's configured image
     compression preset before writing to local `blobs/`.
3. `folders`, `documents`, and `resources` rows are staged in a single SQLite
   transaction; files are written atomically inside the transaction callback. A
   write failure rolls back SQL rows and cleans up the partial package directory
   plus any newly written blobs (never deleting pre-existing shared blobs).

## Local Storage Mapping

```text
{app-root}/moyue_index.db
{app-root}/blobs/{sha256}.{ext}
{app-root}/markdown/{folder-id}/...
{app-root}/html/{folder-id}/...
{app-root}/rss/{folder-id}/feed.xml
```

Only relative paths are stored in SQLite (`resources.blob_path` points into
`blobs/` for CAS images, while legacy pre-v7 records have `blob_path = NULL` and
remain readable via `resources.relative_path`). Absolute paths are resolved at
runtime by `PackageFileStore`.
