package com.secretvault.app.data.remote

import kotlinx.serialization.Serializable

// Mirrors server/SecretVault.Api/Contracts/Dtos.cs. Binary values are base64.

@Serializable data class PreLoginRequest(val userId: String)
@Serializable data class PreLoginResponse(val clientSalt: String, val kdfParams: String)

@Serializable
data class RegisterRequest(
    val userId: String,
    val authKey: String,
    val clientSalt: String,
    val kdfParams: String,
    val wrappedVaultKey: String,
    val recoveryWrappedVaultKey: String,
    val recoverySalt: String,
    val recoveryAuthKey: String,
    val securityQuestion: String,
    val securityAnswer: String,
    val deviceName: String,
    val devicePublicKey: String,
)

@Serializable data class RegisterResponse(val deviceId: String)

@Serializable data class LoginRequest(val userId: String, val authKey: String)
@Serializable data class LoginStep1Response(val mfaToken: String, val securityQuestion: String, val expiresIn: Int)
@Serializable data class SecurityAnswerRequest(val mfaToken: String, val answer: String)
@Serializable data class LoginStep2Response(val mfaToken: String, val challengeId: String, val deviceNonce: String, val expiresIn: Int)
@Serializable data class DeviceProofRequest(val mfaToken: String, val deviceId: String, val signature: String)
@Serializable data class EnrollDeviceRequest(val mfaToken: String, val deviceName: String, val devicePublicKey: String, val signature: String)

@Serializable data class AccountKeys(val clientSalt: String, val kdfParams: String, val wrappedVaultKey: String)

@Serializable
data class TokenResponse(
    val accessToken: String,
    val refreshToken: String,
    val expiresIn: Int,
    val scope: String,
    val deviceId: String,
    val passwordExpired: Boolean,
    val passwordExpiresAt: String,
    val keys: AccountKeys,
)

@Serializable data class RefreshRequest(val refreshToken: String)
@Serializable data class ChangePasswordRequest(val currentAuthKey: String, val newAuthKey: String, val newWrappedVaultKey: String)
@Serializable data class ForgotStartRequest(val userId: String, val securityAnswer: String)

@Serializable
data class ForgotStartResponse(
    val resetToken: String,
    val recoveryWrappedVaultKey: String,
    val recoverySalt: String,
    val clientSalt: String,
    val kdfParams: String,
    val expiresIn: Int,
)

@Serializable data class ForgotCompleteRequest(val resetToken: String, val recoveryAuthKey: String, val newAuthKey: String, val newWrappedVaultKey: String)
@Serializable data class AccountResponse(val userId: String, val passwordChangedAt: String, val passwordExpiresAt: String, val daysUntilExpiry: Int)

@Serializable data class VaultItemDto(val id: String, val version: Int, val payload: String? = null, val updatedAt: String, val isDeleted: Boolean)
@Serializable data class VaultItemVersionDto(val itemId: String, val version: Int, val payload: String, val createdAt: String)
@Serializable data class PutVaultItemRequest(val expectedVersion: Int, val payload: String)
@Serializable data class SyncResponse(val items: List<VaultItemDto>, val serverTime: String)
@Serializable data class DeviceDto(val id: String, val name: String, val createdAt: String, val lastSeenAt: String, val revoked: Boolean, val current: Boolean)

@Serializable data class ProblemDetails(val title: String? = null, val status: Int? = null, val code: String? = null)
