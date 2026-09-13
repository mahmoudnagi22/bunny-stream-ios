import AVFoundation

class FairPlayStreamHandler: NSObject, AVAssetResourceLoaderDelegate {
  private let videoId: String
  private let libraryId: Int
  private let urlSession = URLSession(configuration: .default)
  private var certificateURL: URL
  private var licenseURL: URL
  private var headers: [String: String]?
  
  init(videoId: String, libraryId: Int, headers: [String: String]? = nil) {
    self.videoId = videoId
    self.libraryId = libraryId
    self.certificateURL = URL(string: "\(Constants.videoCoreBaseUrlString)/FairPlay/\(libraryId)/certificate")!
    self.licenseURL = URL(string: "\(Constants.videoCoreBaseUrlString)/FairPlay/\(libraryId)/license/?videoId=\(videoId)")!
    self.headers = headers
  }
  
  func setupAssetPlayback(url: URL) -> AVPlayerItem {
    var options: [String: Any]? = nil
    if let headers = self.headers {
      options = ["AVURLAssetHTTPHeaderFieldsKey": headers]
    }
    let asset = AVURLAsset(url: url, options: options)
    asset.resourceLoader.setDelegate(self, queue: DispatchQueue.main)
    return AVPlayerItem(asset: asset)
  }
  
  func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
    if let url = loadingRequest.request.url,
       url.scheme == "skd",
       let host = url.host,
       let contentIdentifier = Data(base64Encoded: host) {
      Task {
        await handleFairPlayRequest(loadingRequest: loadingRequest, contentIdentifier: contentIdentifier)
      }
      return true
    }
    return false
  }
}

private extension FairPlayStreamHandler {
  func handleFairPlayRequest(loadingRequest: AVAssetResourceLoadingRequest, contentIdentifier: Data) async {
    do {
      let certificateData = try await fetchCertificate(contentIdentifier: contentIdentifier)
      let spcData = try loadingRequest.streamingContentKeyRequestData(forApp: certificateData, contentIdentifier: contentIdentifier)
      let ckcData = try await fetchCKC(spcData: spcData)
      loadingRequest.dataRequest?.respond(with: ckcData)
      loadingRequest.finishLoading()
    } catch {
      loadingRequest.finishLoading(with: error)
    }
  }
  
  private func fetchCertificate(contentIdentifier: Data) async throws -> Data {
    let (data, response) = try await urlSession.data(from: certificateURL)
    if let httpResponse = response as? HTTPURLResponse, !(200...299).contains(httpResponse.statusCode) {
      throw FairPlayHandlerError.invalidCertificateData
    }
    return data
  }
  
  private func fetchCKC(spcData: Data) async throws -> Data {
    var request = URLRequest(url: licenseURL)
    request.httpMethod = "POST"
    request.httpBody = spcData
    request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
    
    let (data, response) = try await urlSession.data(for: request)
    if let httpResponse = response as? HTTPURLResponse, !(200...299).contains(httpResponse.statusCode) {
      throw FairPlayHandlerError.invalidCKCData
    }
    return data
  }
}
