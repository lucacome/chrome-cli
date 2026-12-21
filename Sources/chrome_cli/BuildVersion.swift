// Fallback for plain `swift build`; mise tasks stamp the generated version with -DSTAMPED_BUILD_VERSION.
#if !STAMPED_BUILD_VERSION
enum BuildVersion {
    static let value = "dev"
}
#endif
