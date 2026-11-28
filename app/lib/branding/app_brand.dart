/// Public identity only. Protocol identifiers, account providers and device models
/// keep their existing names and contracts.
abstract final class AppBrand {
  static const name = 'Hollamuse';
  static const website = 'https://www.hollamuse.com/';
  static const websiteHost = 'hollamuse.com';

  // Supply real destinations when the Hollamuse services are ready. An absent
  // support/help destination keeps its entry hidden rather than sending people
  // to the upstream project's customer service.
  static const supportUrl = String.fromEnvironment('HOLLAMUSE_SUPPORT_URL');
  static const helpUrl = String.fromEnvironment('HOLLAMUSE_HELP_URL');
  static const shopUrl = String.fromEnvironment('HOLLAMUSE_SHOP_URL');

  // These documents describe the current upstream service. Replace them with
  // reviewed Hollamuse documents before distributing an independently operated app.
  static const privacyUrl = String.fromEnvironment(
    'HOLLAMUSE_PRIVACY_URL',
    defaultValue: 'https://www.omi.me/pages/privacy',
  );
  static const termsUrl = String.fromEnvironment(
    'HOLLAMUSE_TERMS_URL',
    defaultValue: 'https://www.omi.me/pages/terms-of-service',
  );
}
