/// Razorpay Standard Checkout config.
///
/// Only the Key ID lives here — it's a public identifier, meant to ship in
/// the client (Razorpay's own docs use it this way). The Key Secret is a
/// different matter: it authenticates server-to-server API calls and must
/// never be embedded in the app. This test-mode integration doesn't need it
/// at all — Standard Checkout only ever asks the client for the Key ID.
///
/// TEST MODE ONLY. Swap for a Key ID from Live Mode (and re-check this
/// comment still holds) before this ever takes a real payment.
class RazorpayConstants {
  RazorpayConstants._();

  static const String keyId = 'rzp_test_Tg0eRYAWJEcD5L';
}
