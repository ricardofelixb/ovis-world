extends RefCounted

const SUFFIXES: Dictionary[String, String] = {
	"Linux": "-linux-x86_64.tar.gz",
	"macOS": "-macos-arm64.zip",
	"Windows": "-windows-x86_64.zip",
}


static func asset_suffix(platform: String = OS.get_name()) -> String:
	return SUFFIXES.get(platform, "")
