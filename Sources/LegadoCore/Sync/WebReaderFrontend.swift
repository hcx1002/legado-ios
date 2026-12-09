import Foundation

/// Loads the compiled React + Tailwind CSS + Vite single-file Desktop Web Reader SPA
/// bundled offline as `web-reader.html` (zero external CDN dependencies).
public enum WebReaderFrontend {
    public static let htmlData: Data = {
        if let url = locateBundleResource(),
           let data = try? Data(contentsOf: url),
           !data.isEmpty {
            return data
        }
        return Data(fallbackHTML.utf8)
    }()

    public static let html: String = {
        String(decoding: htmlData, as: UTF8.self)
    }()

    private static func locateBundleResource() -> URL? {
        #if SWIFT_PACKAGE
        if let url = Bundle.module.url(forResource: "web-reader", withExtension: "html") {
            return url
        }
        #endif
        if let url = Bundle.main.url(forResource: "web-reader", withExtension: "html") {
            return url
        }
        if let url = Bundle(for: WebReaderServer.self).url(forResource: "web-reader", withExtension: "html") {
            return url
        }
        return nil
    }

    private static let fallbackHTML = """
    <!DOCTYPE html>
    <html lang="zh-CN">
    <head>
      <meta charset="UTF-8" />
      <meta name="viewport" content="width=device-width, initial-scale=1.0" />
      <title>幻彩希阅读 · 桌面书房</title>
    </head>
    <body style="font-family:-apple-system,BlinkMacSystemFont,sans-serif;padding:40px;text-align:center;">
      <h2>幻彩希阅读 · 桌面书房</h2>
      <p>未找到内置前端资源 web-reader.html，请重新构建 WebReaderUI。</p>
    </body>
    </html>
    """
}
