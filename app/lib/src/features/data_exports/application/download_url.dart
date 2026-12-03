/// The file store returns a signed HTTP(S) URL for a browser download.
Uri? dataExportDownloadUrl(String value) {
  final url = Uri.tryParse(value);
  if (url == null ||
      url.host.isEmpty ||
      url.userInfo.isNotEmpty ||
      (url.scheme != 'https' && url.scheme != 'http')) {
    return null;
  }
  return url;
}
