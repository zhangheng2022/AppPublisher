import com.android.apksig.ApkVerifier;
import com.android.apksig.apk.ApkFormatException;
import java.io.File;
import java.security.MessageDigest;
import java.util.HexFormat;
import java.util.TreeSet;

public final class VerifyApk {
    public static void main(String[] args) throws Exception {
        try {
            var result = new ApkVerifier.Builder(new File(args[0])).build().verify();
            if (!result.isVerified()) {
                System.out.println("INVALID");
                return;
            }
            var digests = new TreeSet<String>();
            for (var cert : result.getSignerCertificates()) {
                var hash = MessageDigest.getInstance("SHA-256").digest(cert.getEncoded());
                digests.add(HexFormat.of().formatHex(hash));
            }
            System.out.println(String.join(",", digests));
        } catch (ApkFormatException e) {
            System.out.println("INVALID");
        }
    }
}
