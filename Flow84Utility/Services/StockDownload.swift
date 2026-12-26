import Foundation

enum StockDownload {
    static let url = URL(
        string:
            "https://raw.githubusercontent.com/vsydorenko91/lofree-flow-via/a9b3cd0a00b0bbc483e2f589208400f941828653/stock/CompxUpgradeBinFile.bin"
    )!

    static func fetch() async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 45
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
            http.url == url
        else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < FirmwareValidator.size else { throw FirmwareError.size }
            data.append(byte)
        }
        try FirmwareValidator.validate(data, as: .stock)
        return data
    }
}
