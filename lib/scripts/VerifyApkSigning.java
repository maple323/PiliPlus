import com.android.apksig.ApkVerifier;
import java.io.File;
import java.security.MessageDigest;
import java.util.HexFormat;

public class VerifyApkSigning {
    public static void main(String[] args) throws Exception {
        if (args.length != 2 || !args[1].matches("[0-9a-f]{64}")) {
            throw new IllegalArgumentException("Usage: VerifyApkSigning APK expected-sha256");
        }
        var result = new ApkVerifier.Builder(new File(args[0])).build().verify();
        if (!result.isVerified() || !result.isVerifiedUsingV2Scheme()) {
            throw new SecurityException("APK signature does not verify using v2");
        }
        var certs = result.getSignerCertificates();
        if (certs.size() != 1) {
            throw new SecurityException("Expected exactly one APK signer, found " + certs.size());
        }
        var digest = MessageDigest.getInstance("SHA-256").digest(certs.get(0).getEncoded());
        String actual = HexFormat.of().formatHex(digest);
        if (!actual.equals(args[1])) {
            throw new SecurityException("Unexpected APK signer fingerprint: " + actual);
        }
        System.out.println("Release signing certificate verified: " + actual);
    }
}
