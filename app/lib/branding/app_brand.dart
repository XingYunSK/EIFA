/// Public identity only. Protocol identifiers, account providers and device models
/// keep their existing names and contracts.
abstract final class AppBrand {
  static const name = 'Hollamuse';
  static const website = 'https://www.hollamuse.com/';
  static const websiteHost = 'hollamuse.com';

  // Supply real destinations when the Hollamuse services are ready. An absent
  // shop destination keeps its entry hidden rather than sending people
  // to the upstream project's store.
  static const supportUrl = String.fromEnvironment(
    'HOLLAMUSE_SUPPORT_URL',
    defaultValue: 'https://www.hollamuse.com/support',
  );
  static const helpUrl = String.fromEnvironment(
    'HOLLAMUSE_HELP_URL',
    defaultValue: 'https://www.hollamuse.com/faq',
  );
  static const shopUrl = String.fromEnvironment('HOLLAMUSE_SHOP_URL');

  // These documents describe Hollamuse's terms and privacy policy. Override at
  // build time via HOLLAMUSE_PRIVACY_URL / HOLLAMUSE_TERMS_URL when needed.
  static const privacyUrl = String.fromEnvironment(
    'HOLLAMUSE_PRIVACY_URL',
    defaultValue: 'https://www.hollamuse.com/legal/privacy',
  );
  static const termsUrl = String.fromEnvironment(
    'HOLLAMUSE_TERMS_URL',
    defaultValue: 'https://www.hollamuse.com/legal/terms',
  );
}
