import java.nio.charset.StandardCharsets;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.Signature;
import java.util.Arrays;
import javax.crypto.KEM;
import javax.crypto.SecretKey;

// Checks the algorithms that the PQC-MLKEM and PQC-MLDSA dependencies stand
// for. ML-KEM (FIPS 203): a key pair is generated, a secret is encapsulated
// for it and decapsulated again. ML-DSA (FIPS 204): a key pair is generated,
// a message is signed and the signature verified. Every parameter set is
// covered; any failure throws, so java exits non-zero.
public class PqcProbe {
    public static void main(String[] args) throws Exception {
        // Ciphertext sizes are those of FIPS 203, table 3.
        String[] kemSets = {"ML-KEM-512", "ML-KEM-768", "ML-KEM-1024"};
        int[] ciphertextBytes = {768, 1088, 1568};
        for (int i = 0; i < kemSets.length; i++) {
            KeyPair pair = KeyPairGenerator.getInstance(kemSets[i]).generateKeyPair();
            KEM kem = KEM.getInstance(kemSets[i]);
            KEM.Encapsulated sent = kem.newEncapsulator(pair.getPublic()).encapsulate();
            SecretKey received = kem.newDecapsulator(pair.getPrivate()).decapsulate(sent.encapsulation());
            if (sent.encapsulation().length != ciphertextBytes[i]) {
                throw new IllegalStateException(kemSets[i] + " ciphertext is "
                    + sent.encapsulation().length + " bytes, expected " + ciphertextBytes[i]);
            }
            byte[] secret = sent.key().getEncoded();
            if (secret.length != 32 || !Arrays.equals(secret, received.getEncoded())) {
                throw new IllegalStateException(kemSets[i] + " shared secrets differ");
            }
        }

        // Signature sizes are those of FIPS 204, table 2.
        String[] dsaSets = {"ML-DSA-44", "ML-DSA-65", "ML-DSA-87"};
        int[] signatureBytes = {2420, 3309, 4627};
        byte[] message = "post-quantum probe".getBytes(StandardCharsets.UTF_8);
        for (int i = 0; i < dsaSets.length; i++) {
            KeyPair pair = KeyPairGenerator.getInstance(dsaSets[i]).generateKeyPair();
            Signature signer = Signature.getInstance(dsaSets[i]);
            signer.initSign(pair.getPrivate());
            signer.update(message);
            byte[] signature = signer.sign();
            if (signature.length != signatureBytes[i]) {
                throw new IllegalStateException(dsaSets[i] + " signature is "
                    + signature.length + " bytes, expected " + signatureBytes[i]);
            }
            Signature verifier = Signature.getInstance(dsaSets[i]);
            verifier.initVerify(pair.getPublic());
            verifier.update(message);
            if (!verifier.verify(signature)) {
                throw new IllegalStateException(dsaSets[i] + " signature does not verify");
            }
            // The same signature must not verify for another message.
            verifier.initVerify(pair.getPublic());
            verifier.update(message, 1, message.length - 1);
            if (verifier.verify(signature)) {
                throw new IllegalStateException(dsaSets[i] + " verified a changed message");
            }
        }
        System.out.println("pqc ok: " + String.join(", ", kemSets) + ", " + String.join(", ", dsaSets));
    }
}
