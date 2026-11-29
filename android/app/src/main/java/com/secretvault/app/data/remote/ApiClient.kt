package com.secretvault.app.data.remote

import com.secretvault.app.BuildConfig
import kotlinx.serialization.json.Json
import okhttp3.Authenticator
import okhttp3.CertificatePinner
import okhttp3.ConnectionSpec
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.Route
import okhttp3.TlsVersion
import retrofit2.HttpException
import retrofit2.Retrofit
import retrofit2.converter.kotlinx.serialization.asConverterFactory
import java.io.IOException
import java.util.concurrent.TimeUnit

class ApiException(val status: Int, val code: String, message: String) : Exception(message)

/** Supplies and stores tokens for the HTTP layer. */
interface TokenStore {
    fun accessToken(): String?
    fun refreshToken(): String?
    fun onTokens(t: TokenResponse)
    fun onSessionInvalid()
}

class ApiClient(tokens: TokenStore) {
    val json = Json { ignoreUnknownKeys = true; explicitNulls = false }

    private fun baseClient(): OkHttpClient.Builder {
        val b = OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .retryOnConnectionFailure(true)
        if (BuildConfig.API_BASE_URL.startsWith("https://")) {
            // TLS 1.2+ only with modern cipher suites.
            b.connectionSpecs(listOf(ConnectionSpec.Builder(ConnectionSpec.RESTRICTED_TLS)
                .tlsVersions(TlsVersion.TLS_1_3, TlsVersion.TLS_1_2).build()))
            val pins = BuildConfig.CERT_PINS.split(',').map { it.trim() }.filter { it.startsWith("sha256/") }
            if (pins.isNotEmpty()) {
                val host = BuildConfig.API_BASE_URL.toHttpUrl().host
                b.certificatePinner(CertificatePinner.Builder().apply { pins.forEach { add(host, it) } }.build())
            }
        } else {
            b.connectionSpecs(listOf(ConnectionSpec.CLEARTEXT)) // debug builds against 10.0.2.2 only
        }
        return b
    }

    private val refreshApi: RefreshApi = Retrofit.Builder()
        .baseUrl(BuildConfig.API_BASE_URL)
        .client(baseClient().build())
        .addConverterFactory(json.asConverterFactory("application/json".toMediaType()))
        .build()
        .create(RefreshApi::class.java)

    private val authInterceptor = Interceptor { chain ->
        val req = chain.request()
        val token = tokens.accessToken()
        val needsAuth = !req.url.encodedPath.startsWith("/auth/") || isChangePassword(req)
        chain.proceed(if (token != null && needsAuth)
            req.newBuilder().header("Authorization", "Bearer $token").build() else req)
    }

    /** On 401 from a protected endpoint, rotate the refresh token once and retry. */
    private val authenticator = object : Authenticator {
        @Synchronized
        override fun authenticate(route: Route?, response: Response): Request? {
            // A 401 from /auth/* means wrong credentials, not an expired access token.
            if (response.request.url.encodedPath.startsWith("/auth/")) return null
            if (response.priorResponse != null) return null
            val current = tokens.accessToken()
            val sent = response.request.header("Authorization")?.removePrefix("Bearer ")
            if (current != null && current != sent) {
                // Another request already refreshed.
                return response.request.newBuilder().header("Authorization", "Bearer $current").build()
            }
            val refresh = tokens.refreshToken() ?: return null
            return try {
                val r = refreshApi.refresh(RefreshRequest(refresh)).execute()
                val body = r.body()
                if (!r.isSuccessful || body == null) {
                    tokens.onSessionInvalid()
                    null
                } else {
                    tokens.onTokens(body)
                    response.request.newBuilder().header("Authorization", "Bearer ${body.accessToken}").build()
                }
            } catch (e: IOException) {
                null
            }
        }
    }

    private fun isChangePassword(r: Request) = r.url.encodedPath == "/auth/change-password"

    val api: VaultApi = Retrofit.Builder()
        .baseUrl(BuildConfig.API_BASE_URL)
        .client(baseClient().addInterceptor(authInterceptor).authenticator(authenticator).build())
        .addConverterFactory(json.asConverterFactory("application/json".toMediaType()))
        .build()
        .create(VaultApi::class.java)

    /** Runs a call and converts HTTP failures to [ApiException] with the server's error code. */
    suspend fun <T> call(block: suspend VaultApi.() -> T): T = try {
        api.block()
    } catch (e: HttpException) {
        val problem = runCatching {
            json.decodeFromString(ProblemDetails.serializer(), e.response()?.errorBody()?.string().orEmpty())
        }.getOrNull()
        throw ApiException(e.code(), problem?.code ?: "HTTP_${e.code()}", problem?.title ?: "Request failed (${e.code()}).")
    } catch (e: IOException) {
        throw ApiException(0, "NETWORK", "Can't reach the SecretVault server. Check your connection.")
    }
}
