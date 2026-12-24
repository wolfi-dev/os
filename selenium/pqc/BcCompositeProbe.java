import java.io.FileInputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.Provider;
import java.security.Security;
import java.security.Signature;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.util.Arrays;

// Checks what the PQC-RFC-10073 dependency stands for: Composite ML-DSA for
// X.509 (RFC 10073), with the Bouncy Castle copy on the class path. Every
// service is requested from that provider object, by the object identifier
// that the RFC assigns to the combination.
//
// The certificate in rfc10073-mldsa44-ed25519.pem is the self-signed one that
// appendix E of the RFC gives for id-MLDSA44-Ed25519-SHA512. Bouncy Castle
// reads it and verifies its signature with its own key (test 2 of that
// appendix), so a copy that follows an earlier draft fails here. Then, for
// each of the eighteen combinations, a key pair is generated, a message is
// signed and the signature verified. Any failure throws, so java exits
// non-zero.
//
// Bouncy Castle is loaded by name. The optional argument is the package
// prefix that a shaded jar puts in front of org.bouncycastle.
public class BcCompositeProbe {
    private static final byte[] MESSAGE = "composite ML-DSA probe".getBytes(StandardCharsets.UTF_8);
    private static final String CERTIFICATE = "rfc10073-mldsa44-ed25519.pem";
    private static final String CERTIFICATE_SET = "id-MLDSA44-Ed25519-SHA512";

    // RFC 10073, section 6: the combinations are 1.3.6.1.5.5.7.6.37 to .54,
    // in this order.
    private static final String ARC = "1.3.6.1.5.5.7.6.";
    private static final int FIRST = 37;
    private static final String[] SETS = {
        "id-MLDSA44-RSA2048-PSS-SHA256", "id-MLDSA44-RSA2048-PKCS15-SHA256",
        "id-MLDSA44-Ed25519-SHA512", "id-MLDSA44-ECDSA-P256-SHA256",
        "id-MLDSA65-RSA3072-PSS-SHA512", "id-MLDSA65-RSA3072-PKCS15-SHA512",
        "id-MLDSA65-RSA4096-PSS-SHA512", "id-MLDSA65-RSA4096-PKCS15-SHA512",
        "id-MLDSA65-ECDSA-P256-SHA512", "id-MLDSA65-ECDSA-P384-SHA512",
        "id-MLDSA65-ECDSA-brainpoolP256r1-SHA512", "id-MLDSA65-Ed25519-SHA512",
        "id-MLDSA87-ECDSA-P384-SHA512", "id-MLDSA87-ECDSA-brainpoolP384r1-SHA512",
        "id-MLDSA87-Ed448-SHAKE256", "id-MLDSA87-RSA3072-PSS-SHA512",
        "id-MLDSA87-RSA4096-PSS-SHA512", "id-MLDSA87-ECDSA-P521-SHA512",
    };
    // RFC 10073, table 6: public key and signature bytes. An RSA public key
    // has this size with e = 65537. An ECDSA signature is DER, so its size
    // is a maximum.
    private static final int[] PUBLIC_BYTES = {
        1582, 1582, 1344, 1377, 2350, 2350, 2478, 2478, 2017,
        2049, 2017, 1984, 2689, 2689, 2649, 2990, 3118, 2725,
    };
    private static final int[] SIGNATURE_BYTES = {
        2676, 2676, 2484, 2492, 3693, 3693, 3821, 3821, 3381,
        3413, 3381, 3373, 4731, 4731, 4741, 5011, 5139, 4766,
    };

    public static void main(String[] args) throws Exception {
        String bc = (args.length > 0 ? args[0] : "") + "org.bouncycastle.";
        Class<?> providerClass = Class.forName(bc + "jce.provider.BouncyCastleProvider");
        Provider provider = (Provider) providerClass.getDeclaredConstructor().newInstance();
        // The composite services ask for their component algorithms by provider
        // name, so the provider is registered too, after the JDK's own.
        Security.addProvider(provider);

        X509Certificate certificate;
        try (InputStream in = new FileInputStream(CERTIFICATE)) {
            certificate = (X509Certificate) CertificateFactory.getInstance("X.509", provider)
                .generateCertificate(in);
        }
        String certificateOid = ARC + (FIRST + Arrays.asList(SETS).indexOf(CERTIFICATE_SET));
        if (!certificate.getSigAlgOID().equals(certificateOid)) {
            throw new IllegalStateException(CERTIFICATE + " is signed with "
                + certificate.getSigAlgOID() + ", expected " + certificateOid);
        }
        implementedBy(certificate.getPublicKey(), CERTIFICATE_SET, bc);
        certificate.verify(certificate.getPublicKey(), provider);
        // The same signature must not verify for another TBSCertificate.
        byte[] tbs = certificate.getTBSCertificate();
        tbs[tbs.length - 1] ^= 1;
        Signature verifier = Signature.getInstance(certificateOid, provider);
        verifier.initVerify(certificate.getPublicKey());
        verifier.update(tbs);
        if (verifier.verify(certificate.getSignature())) {
            throw new IllegalStateException(CERTIFICATE + " verified a changed TBSCertificate");
        }

        for (int i = 0; i < SETS.length; i++) {
            signAndVerify(SETS[i], ARC + (FIRST + i), PUBLIC_BYTES[i], SIGNATURE_BYTES[i], provider, bc);
        }

        System.out.println("bc composite ok: " + provider.getName() + " " + provider.getVersionStr()
            + " from " + providerClass.getProtectionDomain().getCodeSource().getLocation()
            + ": the RFC 10073 certificate for " + CERTIFICATE_SET + " and "
            + SETS.length + " Composite ML-DSA combinations");
    }

    private static void implementedBy(Object key, String set, String bc) {
        if (key == null) {
            throw new IllegalStateException(set + " key is not recognised");
        }
        String implementation = key.getClass().getName();
        if (!implementation.startsWith(bc)) {
            throw new IllegalStateException(set + " key is a " + implementation + ", not from " + bc);
        }
    }

    private static void signAndVerify(String set, String oid, int publicBytes, int signatureBytes,
            Provider provider, String bc) throws Exception {
        KeyPair pair = KeyPairGenerator.getInstance(oid, provider).generateKeyPair();
        implementedBy(pair.getPrivate(), set, bc);
        // SubjectPublicKeyInfo: a 4-byte SEQUENCE header, the 12-byte
        // AlgorithmIdentifier (the object identifier, no parameters) and a
        // 5-byte BIT STRING header before the raw key.
        byte[] spki = pair.getPublic().getEncoded();
        byte[] algorithm = Arrays.copyOfRange(spki, 4, 16);
        byte[] expected = {0x30, 0x0a, 0x06, 0x08, 0x2b, 0x06, 0x01, 0x05, 0x05, 0x07, 0x06,
            (byte) Integer.parseInt(oid.substring(ARC.length()))};
        if (!Arrays.equals(algorithm, expected)) {
            throw new IllegalStateException(set + " public key is not encoded under " + oid);
        }
        if (spki.length - 21 != publicBytes) {
            throw new IllegalStateException(set + " public key is "
                + (spki.length - 21) + " bytes, expected " + publicBytes);
        }

        Signature signer = Signature.getInstance(oid, provider);
        signer.initSign(pair.getPrivate());
        signer.update(MESSAGE);
        byte[] signature = signer.sign();
        boolean der = set.contains("ECDSA");
        if (signature.length > signatureBytes || signature.length < signatureBytes - (der ? 8 : 0)) {
            throw new IllegalStateException(set + " signature is "
                + signature.length + " bytes, expected " + signatureBytes);
        }
        Signature verifier = Signature.getInstance(oid, provider);
        verifier.initVerify(pair.getPublic());
        verifier.update(MESSAGE);
        if (!verifier.verify(signature)) {
            throw new IllegalStateException(set + " signature does not verify");
        }
        // The same signature must not verify for another message.
        verifier.initVerify(pair.getPublic());
        verifier.update(MESSAGE, 1, MESSAGE.length - 1);
        if (verifier.verify(signature)) {
            throw new IllegalStateException(set + " verified a changed message");
        }
    }
}
