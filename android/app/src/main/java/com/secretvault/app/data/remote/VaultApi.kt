package com.secretvault.app.data.remote

import retrofit2.http.Body
import retrofit2.http.DELETE
import retrofit2.http.GET
import retrofit2.http.POST
import retrofit2.http.PUT
import retrofit2.http.Path
import retrofit2.http.Query

interface VaultApi {
    @POST("auth/prelogin") suspend fun preLogin(@Body r: PreLoginRequest): PreLoginResponse
    @POST("auth/register") suspend fun register(@Body r: RegisterRequest): RegisterResponse
    @POST("auth/login") suspend fun login(@Body r: LoginRequest): LoginStep1Response
    @POST("auth/mfa/security-answer") suspend fun securityAnswer(@Body r: SecurityAnswerRequest): LoginStep2Response
    @POST("auth/mfa/device") suspend fun deviceProof(@Body r: DeviceProofRequest): TokenResponse
    @POST("auth/mfa/enroll-device") suspend fun enrollDevice(@Body r: EnrollDeviceRequest): TokenResponse
    @POST("auth/logout") suspend fun logout(@Body r: RefreshRequest)
    @POST("auth/change-password") suspend fun changePassword(@Body r: ChangePasswordRequest): TokenResponse
    @POST("auth/forgot-password/start") suspend fun forgotStart(@Body r: ForgotStartRequest): ForgotStartResponse
    @POST("auth/forgot-password/complete") suspend fun forgotComplete(@Body r: ForgotCompleteRequest)
    @GET("account") suspend fun account(): AccountResponse

    @GET("vault/items") suspend fun items(@Query("since") since: String?): SyncResponse
    @GET("vault/items/{id}") suspend fun item(@Path("id") id: String): VaultItemDto
    @GET("vault/items/{id}/versions") suspend fun versions(@Path("id") id: String): List<VaultItemVersionDto>
    @PUT("vault/items/{id}") suspend fun put(@Path("id") id: String, @Body r: PutVaultItemRequest): VaultItemDto
    @DELETE("vault/items/{id}") suspend fun delete(@Path("id") id: String, @Query("expectedVersion") expectedVersion: Int, @Query("purge") purge: Boolean = false)

    @GET("devices") suspend fun devices(): List<DeviceDto>
    @DELETE("devices/{id}") suspend fun revokeDevice(@Path("id") id: String)
}

/** Separate interface for the refresh call so the authenticator never recurses into itself. */
interface RefreshApi {
    @POST("auth/refresh") fun refresh(@Body r: RefreshRequest): retrofit2.Call<TokenResponse>
}
