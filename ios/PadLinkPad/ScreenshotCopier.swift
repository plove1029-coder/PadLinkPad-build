import Photos
import UIKit

final class ScreenshotCopier: NSObject, PHPhotoLibraryChangeObserver {
    static let shared = ScreenshotCopier()

    private var shots: PHFetchResult<PHAsset>?
    private var started = false
    var onCopied: ((Data) -> Void)?

    func start() {
        guard !started else { return }
        let s = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard s == .authorized else {
            log("스크린샷 클립보드: 사진 권한이 \(s == .limited ? "선택한 사진만" : "없음")이라 끔 — 설정 › PadLink › 사진 › 모든 사진")
            return
        }
        started = true
        shots = Self.fetchShots()
        PHPhotoLibrary.shared().register(self)
        log("스크린샷 클립보드 켜짐")
    }

    private static func fetchShots() -> PHFetchResult<PHAsset> {
        let o = PHFetchOptions()
        o.predicate = NSPredicate(format: "(mediaSubtypes & %d) != 0", PHAssetMediaSubtype.photoScreenshot.rawValue)
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        o.fetchLimit = 5
        return PHAsset.fetchAssets(with: .image, options: o)
    }

    func photoLibraryDidChange(_ change: PHChange) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let old = self.shots, let d = change.changeDetails(for: old) else { return }
            self.shots = d.fetchResultAfterChanges
            guard let a = d.insertedObjects.max(by: { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }),
                  let made = a.creationDate, Date().timeIntervalSince(made) < 60 else { return }
            self.copy(a)
        }
    }

    private func copy(_ a: PHAsset) {
        let o = PHImageRequestOptions()
        o.isNetworkAccessAllowed = false
        o.deliveryMode = .highQualityFormat
        o.version = .current
        PHImageManager.default().requestImageDataAndOrientation(for: a, options: o) { data, uti, _, _ in
            guard let data else { event("스크린샷 클립보드: 그림을 읽지 못함"); return }
            DispatchQueue.main.async {
                UIPasteboard.general.setItems([[uti ?? "public.png": data]], options: [.localOnly: true])
                let wait = a.creationDate.map { String(format: "%.1f", Date().timeIntervalSince($0)) } ?? "?"
                event("스크린샷을 클립보드에 넣음(찍은 뒤 \(wait)초, \(data.count / 1024)KB, \(uti ?? "?"))")
                self.onCopied?(data)
            }
        }
    }
}
