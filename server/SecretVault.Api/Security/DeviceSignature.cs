using System.Security.Cryptography;
using System.Text;

namespace SecretVault.Api.Security;

/// <summary>
/// Verifies the proof-of-possession signature made by the phone's non-exportable Android Keystore key.
/// The phone only signs after the user has entered the correct PIN locally.
/// </summary>
public static class DeviceSignature
{
    public static readonly byte[] Context = Encoding.ASCII.GetBytes("secretvault:mfa-device:v1:");

    public static byte[] MessageFor(Guid challengeId, byte[] nonce) =>
        [.. Context, .. Encoding.ASCII.GetBytes(challengeId.ToString("N")), .. nonce];

    public static bool IsValidPublicKey(byte[] spki)
    {
        try
        {
            using var ecdsa = ECDsa.Create();
            ecdsa.ImportSubjectPublicKeyInfo(spki, out _);
            return ecdsa.KeySize == 256;
        }
        catch (CryptographicException)
        {
            return false;
        }
    }

    public static bool Verify(byte[] spki, byte[] message, byte[] derSignature)
    {
        try
        {
            using var ecdsa = ECDsa.Create();
            ecdsa.ImportSubjectPublicKeyInfo(spki, out _);
            return ecdsa.VerifyData(message, derSignature, HashAlgorithmName.SHA256,
                DSASignatureFormat.Rfc3279DerSequence);
        }
        catch (CryptographicException)
        {
            return false;
        }
    }
}
