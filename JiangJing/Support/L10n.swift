import Foundation

/// Keys live in `Localizable.strings`. English is the development language and the fallback for every unsupported system language; zh-Hans and zh-Hant are shipped alongside it.
enum L10n {
    static var permTitle: String { String(localized: "perm.title") }
    static var permBody: String { String(localized: "perm.body") }
    static var permAllow: String { String(localized: "perm.allow") }
    static var permDeniedTitle: String { String(localized: "perm.denied.title") }
    static var permDeniedBody: String { String(localized: "perm.denied.body") }
    static var permSettings: String { String(localized: "perm.settings") }

    static var cameraStarting: String { String(localized: "camera.starting") }
    static var cameraNoneTitle: String { String(localized: "camera.none.title") }
    static var cameraNoneBody: String { String(localized: "camera.none.body") }
    static var cameraStalledTitle: String { String(localized: "camera.stalled.title") }
    static var cameraStalledBody: String { String(localized: "camera.stalled.body") }
    static var cameraRetry: String { String(localized: "camera.retry") }

    static var hintGestures: String { String(localized: "hint.gestures") }
    static var badgeCloseUp: String { String(localized: "badge.closeup") }

    static var torchOff: String { String(localized: "torch.off") }
    static var torchLow: String { String(localized: "torch.low") }
    static var torchMedium: String { String(localized: "torch.medium") }
    static var torchHigh: String { String(localized: "torch.high") }
    static var torchUnavailableTitle: String { String(localized: "torch.unavailable.title") }
    static var torchUnavailableBody: String { String(localized: "torch.unavailable.body") }

    static var actionPhoto: String { String(localized: "action.photo") }
    static var actionRecord: String { String(localized: "action.record") }
    static var actionStop: String { String(localized: "action.stop") }
    static var actionAudio: String { String(localized: "action.audio") }
    static var actionShare: String { String(localized: "action.share") }
    static var actionContinue: String { String(localized: "action.continue") }
    static var actionClose: String { String(localized: "action.close") }
    static var actionSettings: String { String(localized: "action.settings") }

    static var captureSaving: String { String(localized: "capture.saving") }
    static var captureSaved: String { String(localized: "capture.saved") }
    static var captureSaveDenied: String { String(localized: "capture.saveDenied") }
    static var captureSaveFailed: String { String(localized: "capture.saveFailed") }
    static var captureNotReadyTitle: String { String(localized: "capture.notReady.title") }
    static var captureNotReadyBody: String { String(localized: "capture.notReady.body") }

    static var recordFailedTitle: String { String(localized: "record.failed.title") }
    static var recordFailedBody: String { String(localized: "record.failed.body") }
    static var recordShareHint: String { String(localized: "record.shareHint") }

    static var audioDeniedTitle: String { String(localized: "audio.denied.title") }
    static var audioDeniedBody: String { String(localized: "audio.denied.body") }

    static var freezeHint: String { String(localized: "freeze.hint") }

    static var a11yZoom: String { String(localized: "a11y.zoom") }
    static var a11yPhoto: String { String(localized: "a11y.photo") }
    static var a11yRecord: String { String(localized: "a11y.record") }
    static var a11yStop: String { String(localized: "a11y.stop") }
    static var a11yTorch: String { String(localized: "a11y.torch") }
    static var a11yTorchOff: String { String(localized: "a11y.torch.off") }
    static var a11yAudioOn: String { String(localized: "a11y.audio.on") }
    static var a11yAudioOff: String { String(localized: "a11y.audio.off") }
    static var a11yShare: String { String(localized: "a11y.share") }
    static var a11yContinue: String { String(localized: "a11y.continue") }
    static var a11yPresets: String { String(localized: "a11y.presets") }

    static var mediaTitle: String { String(localized: "media.title") }
    static var mediaPending: String { String(localized: "media.pending") }
    static var mediaUncertain: String { String(localized: "media.uncertain") }
    static var mediaRetention: String { String(localized: "media.retention") }
    static var mediaIncomplete: String { String(localized: "media.incomplete") }
    static var mediaRetry: String { String(localized: "media.retry") }
    static var mediaVerify: String { String(localized: "media.verify") }
    static var mediaDiscard: String { String(localized: "media.discard") }
    static var mediaDiscardConfirm: String { String(localized: "media.discardConfirm") }
    static var mediaDuplicateWarning: String { String(localized: "media.duplicateWarning") }
    /// Format strings with one `%@` size argument; see `MediaLibraryView`.
    static var mediaStorageTotal: String { String(localized: "media.storage.total") }
    static var mediaStorageAvailable: String { String(localized: "media.storage.available") }
    static var mediaSize: String { String(localized: "media.size") }
    static var mediaLowSpace: String { String(localized: "media.lowSpace") }
    static var storageTitle: String { String(localized: "storage.title") }
    static var storageBody: String { String(localized: "storage.body") }
    static var shareFailedTitle: String { String(localized: "share.failed.title") }
    static var shareFailedBody: String { String(localized: "share.failed.body") }
    static var privacyTitle: String { String(localized: "privacy.title") }
    static var privacyOnline: String { String(localized: "privacy.online") }
    static var privacyBody: String { String(localized: "privacy.body") }

    static var supportTitle: String { String(localized: "support.title") }
    static var supportBody: String { String(localized: "support.body") }
    static var supportTipButton: String { String(localized: "support.tipButton") }
    static var supportNotRestorable: String { String(localized: "support.notRestorable") }
    static var supportLoading: String { String(localized: "support.loading") }
    static var a11ySupport: String { String(localized: "a11y.support") }
    static var storeNoticeTipThanks: String { String(localized: "store.notice.tipThanks") }
    static var storeNoticePending: String { String(localized: "store.notice.pending") }
    static var storeNoticeFailed: String { String(localized: "store.notice.failed") }
    static var storeNoticeUnverified: String { String(localized: "store.notice.unverified") }
    static var storeNoticeUnavailable: String { String(localized: "store.notice.unavailable") }
    static var storeRetry: String { String(localized: "store.retry") }

    static var proTitle: String { String(localized: "pro.title") }
    static var proBody: String { String(localized: "pro.body") }
    static var proUnlock: String { String(localized: "pro.unlock") }
    static var proRestore: String { String(localized: "pro.restore") }
    static var proNotNow: String { String(localized: "pro.notNow") }
    static var proStillFree: String { String(localized: "pro.stillFree") }
    static var proUnlocked: String { String(localized: "pro.unlocked") }
    static var proEntryTitle: String { String(localized: "pro.entry.title") }
    static var proEntryPrice: String { String(localized: "pro.entry.price") }
    static var proEntryNoPrice: String { String(localized: "pro.entry.noPrice") }
    static var proPriceOnce: String { String(localized: "pro.price.once") }
    static var proPriceNone: String { String(localized: "pro.price.none") }
    static var proCardFreeze: String { String(localized: "pro.card.freeze") }
    static var proCardFreezePrice: String { String(localized: "pro.card.freezePrice") }
    static var proCardFreezeNoPrice: String { String(localized: "pro.card.freezeNoPrice") }
    static var proCardEditor: String { String(localized: "pro.card.editor") }
    static var proHowTo: String { String(localized: "pro.howTo") }
    static var supportProTitle: String { String(localized: "support.proTitle") }
    static var supportProBody: String { String(localized: "support.proBody") }
    static var storeNoticeRestoreNone: String { String(localized: "store.notice.restoreNone") }
    static var storeNoticeRestored: String { String(localized: "store.notice.restored") }
    static var storeNoticeProUnlocked: String { String(localized: "store.notice.proUnlocked") }
    static var labelAdd: String { String(localized: "label.add") }
    static var labelTitle: String { String(localized: "label.title") }
    static var labelPlaceholder: String { String(localized: "label.placeholder") }
    static var labelShowDate: String { String(localized: "label.showDate") }
    static var labelPosition: String { String(localized: "label.position") }
    static var labelBottomLeft: String { String(localized: "label.bottomLeft") }
    static var labelBottomRight: String { String(localized: "label.bottomRight") }
    static var labelExport: String { String(localized: "label.export") }
    static var labelOriginalKept: String { String(localized: "label.originalKept") }
    static var labelChecking: String { String(localized: "label.checking") }
    static var labelCheckFailed: String { String(localized: "label.checkFailed") }
    static var labelFailed: String { String(localized: "label.failed") }
    static var labelPreview: String { String(localized: "label.preview") }
}
