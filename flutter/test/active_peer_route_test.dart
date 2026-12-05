import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('disconnecting removes only that transport from its peer', () {
    void report(String peer, String connection, String route) {
      updatePeerRoute({'id': peer, 'connection': connection, 'route': route});
    }

    expect(activePeerRoute('a'), isNull);
    report('a', 'desktop', 'lan');
    report('b', 'desktop', 'direct');
    report('a', 'transfer', 'relay');
    expect(activePeerRoute('a'), PeerRoute.relay);
    report('a', 'transfer', '');
    expect(activePeerRoute('a'), PeerRoute.lan);
    report('a', 'reconnected', 'direct');
    report('a', 'desktop', '');
    expect(activePeerRoute('a'), PeerRoute.direct);
    report('a', 'reconnected', '');
    expect(activePeerRoute('a'), isNull);
    expect(activePeerRoute('b'), PeerRoute.direct);
    report('b', 'desktop', '');
  });
}
