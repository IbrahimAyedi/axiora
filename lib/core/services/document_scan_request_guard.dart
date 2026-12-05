/// Prevents a document scan from starting while another request is active.
///
/// The UI remains responsible for rebuilding when [tryStart] or [finish] is
/// called. Keeping the guard independent from Flutter makes the concurrency
/// rule deterministic and easy to test.
class DocumentScanRequestGuard {
  bool _isProcessing = false;

  bool get isProcessing => _isProcessing;

  bool tryStart() {
    if (_isProcessing) return false;
    _isProcessing = true;
    return true;
  }

  void finish() {
    _isProcessing = false;
  }
}
