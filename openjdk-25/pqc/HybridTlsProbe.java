import java.io.IOException;
import java.io.UncheckedIOException;
import java.net.InetAddress;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyStore;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;
import javax.net.ssl.KeyManagerFactory;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLServerSocket;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.TrustManagerFactory;

// Checks what the PQC-RFC-10024 dependency stands for: hybrid key agreement
// in TLS 1.3. A client and a server of this runtime shake hands over loopback
// with the named group given as the argument, such as X25519MLKEM768, as the
// only one enabled on both sides, so the handshake completes only when the
// runtime implements that group. The server certificate comes from this
// runtime's keytool, and the client verifies it and its host name. Any
// failure throws, so java exits non-zero.
public class HybridTlsProbe {
    private static final int TIMEOUT_MS = 30_000;

    public static void main(String[] args) throws Exception {
        String group = args[0];
        char[] password = "probe-only".toCharArray();
        Path store = Path.of("probe-server.p12");
        Files.deleteIfExists(store);
        Process keytool = new ProcessBuilder(
            Path.of(System.getProperty("java.home"), "bin", "keytool").toString(),
            "-genkeypair", "-alias", "server", "-keyalg", "EC", "-groupname", "secp256r1",
            "-dname", "CN=localhost", "-ext", "san=dns:localhost,ip:127.0.0.1", "-validity", "1",
            "-keystore", store.toString(), "-storetype", "PKCS12", "-storepass", new String(password))
            .inheritIO().start();
        if (!keytool.waitFor(TIMEOUT_MS, TimeUnit.MILLISECONDS) || keytool.exitValue() != 0) {
            throw new IllegalStateException("keytool did not create the server certificate");
        }

        KeyStore serverKeys = KeyStore.getInstance(store.toFile(), password);
        KeyManagerFactory keyManagers = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
        keyManagers.init(serverKeys, password);
        SSLContext serverContext = SSLContext.getInstance("TLSv1.3");
        serverContext.init(keyManagers.getKeyManagers(), null, null);

        // The client trusts the server certificate and nothing else.
        KeyStore trusted = KeyStore.getInstance(KeyStore.getDefaultType());
        trusted.load(null, null);
        trusted.setCertificateEntry("server", serverKeys.getCertificate("server"));
        TrustManagerFactory trustManagers = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
        trustManagers.init(trusted);
        SSLContext clientContext = SSLContext.getInstance("TLSv1.3");
        clientContext.init(null, trustManagers.getTrustManagers(), null);

        InetAddress loopback = InetAddress.getLoopbackAddress();
        try (SSLServerSocket listener = (SSLServerSocket) serverContext.getServerSocketFactory()
                .createServerSocket(0, 1, loopback)) {
            listener.setSSLParameters(only(group, listener.getSSLParameters()));
            listener.setSoTimeout(TIMEOUT_MS);
            CompletableFuture<String> served = CompletableFuture.supplyAsync(() -> {
                try (SSLSocket peer = (SSLSocket) listener.accept()) {
                    peer.setSoTimeout(TIMEOUT_MS);
                    peer.getOutputStream().write(peer.getInputStream().read());
                    return peer.getSession().getProtocol();
                } catch (IOException e) {
                    throw new UncheckedIOException(e);
                }
            });
            String protocol;
            String cipherSuite;
            try (SSLSocket client = (SSLSocket) clientContext.getSocketFactory()
                    .createSocket(loopback, listener.getLocalPort())) {
                SSLParameters parameters = only(group, client.getSSLParameters());
                parameters.setEndpointIdentificationAlgorithm("HTTPS");
                client.setSSLParameters(parameters);
                client.setSoTimeout(TIMEOUT_MS);
                client.startHandshake();
                client.getOutputStream().write('p');
                if (client.getInputStream().read() != 'p') {
                    throw new IllegalStateException("the server did not echo the client's byte");
                }
                protocol = client.getSession().getProtocol();
                cipherSuite = client.getSession().getCipherSuite();
            }
            // The client is closed by now, so the server's close does not wait for it.
            String servedProtocol = served.get(TIMEOUT_MS, TimeUnit.MILLISECONDS);
            if (!"TLSv1.3".equals(protocol) || !protocol.equals(servedProtocol)) {
                throw new IllegalStateException("expected TLSv1.3 on both sides, got "
                    + protocol + " and " + servedProtocol);
            }
            System.out.println("hybrid tls ok: " + protocol + " " + cipherSuite
                + " with only " + group + " enabled");
        } finally {
            Files.deleteIfExists(store);
        }
    }

    // TLS 1.3 with one named group: there is no other group to fall back to.
    private static SSLParameters only(String group, SSLParameters parameters) {
        parameters.setProtocols(new String[] {"TLSv1.3"});
        parameters.setNamedGroups(new String[] {group});
        return parameters;
    }
}
