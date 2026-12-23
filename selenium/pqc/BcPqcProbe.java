import java.nio.charset.StandardCharsets;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.PrivateKey;
import java.security.Provider;
import java.security.PublicKey;
import java.security.Signature;
import java.security.spec.AlgorithmParameterSpec;
import java.util.Arrays;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;

// Checks the algorithms that the PQC-MLKEM, PQC-MLDSA and PQC-SLHDSA
// dependencies stand for, with the Bouncy Castle copy on the class path.
// Every service is requested from that provider object, so the JDK's own
// ML-KEM and ML-DSA cannot answer for it.
//
// ML-KEM (FIPS 203): a key pair is generated, a secret is encapsulated for it
// and decapsulated again. ML-DSA (FIPS 204) and SLH-DSA (FIPS 205): a key
// pair is generated, a message is signed and the signature verified. Every
// parameter set is covered; any failure throws, so java exits non-zero.
//
// Bouncy Castle is loaded by name. The optional argument is the package
// prefix that a shaded jar puts in front of org.bouncycastle.
public class BcPqcProbe {
    private static final byte[] MESSAGE = "post-quantum probe".getBytes(StandardCharsets.UTF_8);

    public static void main(String[] args) throws Exception {
        String bc = (args.length > 0 ? args[0] : "") + "org.bouncycastle.";
        Class<?> providerClass = Class.forName(bc + "jce.provider.BouncyCastleProvider");
        Provider provider = (Provider) providerClass.getDeclaredConstructor().newInstance();
        Class<?> generateSpec = Class.forName(bc + "jcajce.spec.KEMGenerateSpec");
        Class<?> extractSpec = Class.forName(bc + "jcajce.spec.KEMExtractSpec");

        // Ciphertext sizes are those of FIPS 203, table 3.
        String[] kemSets = {"ML-KEM-512", "ML-KEM-768", "ML-KEM-1024"};
        int[] ciphertextBytes = {768, 1088, 1568};
        for (int i = 0; i < kemSets.length; i++) {
            KeyPair pair = keyPair(kemSets[i], provider, bc);
            KeyGenerator generator = KeyGenerator.getInstance(kemSets[i], provider);
            generator.init((AlgorithmParameterSpec) generateSpec
                .getConstructor(PublicKey.class, String.class)
                .newInstance(pair.getPublic(), "AES"));
            SecretKey sent = generator.generateKey();
            byte[] encapsulation = (byte[]) sent.getClass().getMethod("getEncapsulation").invoke(sent);
            if (encapsulation.length != ciphertextBytes[i]) {
                throw new IllegalStateException(kemSets[i] + " ciphertext is "
                    + encapsulation.length + " bytes, expected " + ciphertextBytes[i]);
            }
            generator.init((AlgorithmParameterSpec) extractSpec
                .getConstructor(PrivateKey.class, byte[].class, String.class)
                .newInstance(pair.getPrivate(), encapsulation, "AES"));
            SecretKey received = generator.generateKey();
            byte[] secret = sent.getEncoded();
            if (secret.length != 32 || !Arrays.equals(secret, received.getEncoded())) {
                throw new IllegalStateException(kemSets[i] + " shared secrets differ");
            }
        }

        // Signature sizes are those of FIPS 204, table 2.
        String[] mlDsaSets = {"ML-DSA-44", "ML-DSA-65", "ML-DSA-87"};
        int[] mlDsaBytes = {2420, 3309, 4627};
        for (int i = 0; i < mlDsaSets.length; i++) {
            signAndVerify(mlDsaSets[i], mlDsaBytes[i], provider, bc);
        }

        // Signature sizes are those of FIPS 205, table 2.
        String[] slhDsaSets = {
            "SLH-DSA-SHA2-128S", "SLH-DSA-SHA2-128F", "SLH-DSA-SHA2-192S",
            "SLH-DSA-SHA2-192F", "SLH-DSA-SHA2-256S", "SLH-DSA-SHA2-256F",
            "SLH-DSA-SHAKE-128S", "SLH-DSA-SHAKE-128F", "SLH-DSA-SHAKE-192S",
            "SLH-DSA-SHAKE-192F", "SLH-DSA-SHAKE-256S", "SLH-DSA-SHAKE-256F",
        };
        int[] slhDsaBytes = {7856, 17088, 16224, 35664, 29792, 49856};
        for (int i = 0; i < slhDsaSets.length; i++) {
            signAndVerify(slhDsaSets[i], slhDsaBytes[i % slhDsaBytes.length], provider, bc);
        }

        System.out.println("bc pqc ok: " + provider.getName() + " " + provider.getVersionStr()
            + " from " + providerClass.getProtectionDomain().getCodeSource().getLocation()
            + ": " + kemSets.length + " ML-KEM, " + mlDsaSets.length + " ML-DSA and "
            + slhDsaSets.length + " SLH-DSA parameter sets");
    }

    private static KeyPair keyPair(String set, Provider provider, String bc) throws Exception {
        KeyPair pair = KeyPairGenerator.getInstance(set, provider).generateKeyPair();
        String implementation = pair.getPrivate().getClass().getName();
        if (!implementation.startsWith(bc)) {
            throw new IllegalStateException(set + " key is a " + implementation + ", not from " + bc);
        }
        return pair;
    }

    private static void signAndVerify(String set, int signatureBytes, Provider provider, String bc)
            throws Exception {
        KeyPair pair = keyPair(set, provider, bc);
        Signature signer = Signature.getInstance(set, provider);
        signer.initSign(pair.getPrivate());
        signer.update(MESSAGE);
        byte[] signature = signer.sign();
        if (signature.length != signatureBytes) {
            throw new IllegalStateException(set + " signature is "
                + signature.length + " bytes, expected " + signatureBytes);
        }
        Signature verifier = Signature.getInstance(set, provider);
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
