import Foundation
import SutraPersistence
import UniformTypeIdentifiers

/// Resolves user-facing `type:` / `--type` tokens into extension and UTI predicates.
public enum TypeFilterResolver {
    private static let canonicalGroups: [String: (extensions: [String], utiPrefixes: [String])] = [
        "pdf": (["pdf"], ["com.adobe.pdf"]),
        "image": (
            ["png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "gif", "webp", "bmp"],
            ["public.image"]
        ),
        "images": (
            ["png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "gif", "webp", "bmp"],
            ["public.image"]
        ),
        "img": (
            ["png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "gif", "webp", "bmp"],
            ["public.image"]
        ),
        "markdown": (["md", "markdown", "mdown"], ["net.daringfireball.markdown"]),
        "md": (["md", "markdown", "mdown"], ["net.daringfireball.markdown"]),
        "text": (["txt", "text", "log", "rtf"], ["public.plain-text", "public.rtf"]),
        "txt": (["txt", "text", "log"], ["public.plain-text"]),
        "rtf": (["rtf", "rtfd"], ["public.rtf"]),
        "word": (["docx", "doc"], ["org.openxmlformats.wordprocessingml"]),
        "doc": (["docx", "doc"], ["org.openxmlformats.wordprocessingml"]),
        "docx": (["docx"], ["org.openxmlformats.wordprocessingml"]),
        "excel": (["xlsx", "xls", "csv"], ["org.openxmlformats.spreadsheetml"]),
        "spreadsheet": (["xlsx", "xls", "csv"], ["org.openxmlformats.spreadsheetml"]),
        "xlsx": (["xlsx"], ["org.openxmlformats.spreadsheetml"]),
        "csv": (["csv", "tsv"], ["public.comma-separated-values-text"]),
        "powerpoint": (["pptx", "ppt"], ["org.openxmlformats.presentationml"]),
        "slides": (["pptx", "ppt", "key"], ["org.openxmlformats.presentationml"]),
        "pptx": (["pptx"], ["org.openxmlformats.presentationml"]),
        "html": (["html", "htm"], ["public.html"]),
        "json": (["json", "jsonl"], ["public.json"]),
        "xml": (["xml", "plist"], ["public.xml"]),
        "code": (
            [
                "swift", "py", "js", "ts", "tsx", "jsx", "rs", "go", "c", "h", "cpp", "hpp",
                "java", "kt", "sh", "zsh", "yml", "yaml", "toml",
            ],
            ["public.source-code"]
        ),
        "archive": (["zip", "tar", "gz", "tgz", "bz2", "7z"], ["public.archive"]),
        "audio": (["mp3", "m4a", "wav", "aiff", "flac", "aac"], ["public.audio"]),
        "video": (["mp4", "mov", "m4v", "mkv", "avi"], ["public.movie"]),
    ]

    /// Resolves a `type:` alias or extension (with or without leading dot) into extension/UTI filters.
    /// Known aliases map deterministically without relying on LaunchServices availability.
    public static func resolve(_ rawType: String) -> SearchFilterPredicate {
        let trimmed = rawType.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()
        guard !trimmed.isEmpty else {
            return SearchFilterPredicate()
        }

        if let group = canonicalGroups[trimmed] {
            return SearchFilterPredicate(
                extensions: group.extensions, utiPrefixes: group.utiPrefixes)
        }

        var extensions = [trimmed]
        var utiPrefixes: [String] = []
        if let utType = UTType(filenameExtension: trimmed) {
            utiPrefixes.append(utType.identifier)
            if let preferred = utType.preferredFilenameExtension,
                !extensions.contains(preferred.lowercased())
            {
                extensions.append(preferred.lowercased())
            }
        }
        return SearchFilterPredicate(extensions: extensions, utiPrefixes: utiPrefixes)
    }
}
