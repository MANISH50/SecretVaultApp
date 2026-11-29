# --- SQLCipher (JNI) ---
-keep class net.zetetic.database.** { *; }
-dontwarn net.zetetic.database.**

# --- BouncyCastle (only the Argon2/HKDF classes are used; R8 shrinks the rest) ---
-dontwarn org.bouncycastle.**

# --- kotlinx.serialization: keep generated serializers for our DTOs ---
-keepclassmembers @kotlinx.serialization.Serializable class com.secretvault.** {
    *** Companion;
    kotlinx.serialization.KSerializer serializer(...);
}
-keep,includedescriptorclasses class com.secretvault.**$$serializer { *; }

# --- Retrofit interfaces use reflection on generic signatures ---
-keepattributes Signature, InnerClasses, EnclosingMethod, RuntimeVisibleAnnotations
-keep,allowobfuscation interface com.secretvault.app.data.remote.VaultApi

# --- Never ship logging in release builds (no secrets in logcat) ---
-assumenosideeffects class android.util.Log {
    public static int v(...);
    public static int d(...);
    public static int i(...);
    public static int w(...);
    public static int e(...);
}

# Obfuscate aggressively and drop source file names from stack traces.
-repackageclasses ''
-renamesourcefileattribute SourceFile
