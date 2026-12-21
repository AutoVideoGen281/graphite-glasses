package com.graphiteglasses.phone;

import org.drinkless.tdlib.JsonClient;

/**
 * TDLib's JSON interface. The library marks JsonClient internal for Kotlin, though it is public to Java,
 * so the Kotlin client reaches it through here. Creating it loads libtdjsonjava.so.
 */
final class TDJson {
    private final JsonClient client = new JsonClient();

    int createClientId() { return client.createClientId(); }
    void send(int clientId, String request) { client.send(clientId, request); }
    /** The next answer or update of any client as JSON, or null after waiting this many seconds. */
    String receive(double timeout) { return client.receive(timeout); }
}
