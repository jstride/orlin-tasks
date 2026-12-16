/// A remote href is unique only within an account. Keep its URL intact for
/// requests and use this scoped identifier for local references and keys.
/// The separator is percent-encoded in a serialized HTTP(S) URI.
String calDavResourceId(String accountId, Uri resource) =>
    '$accountId$calDavIdSeparator$resource';

const calDavIdSeparator = '|';
