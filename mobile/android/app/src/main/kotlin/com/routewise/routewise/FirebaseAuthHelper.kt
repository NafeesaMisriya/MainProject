package com.routewise.routewise

import android.app.Activity
import android.os.CancellationSignal
import androidx.core.content.ContextCompat
import androidx.credentials.ClearCredentialStateRequest
import androidx.credentials.CredentialManager
import androidx.credentials.CredentialManagerCallback
import androidx.credentials.CustomCredential
import androidx.credentials.GetCredentialRequest
import androidx.credentials.GetCredentialResponse
import androidx.credentials.exceptions.ClearCredentialException
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.GetCredentialException
import com.google.android.libraries.identity.googleid.GetGoogleIdOption
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential
import com.google.firebase.FirebaseApp
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.auth.FirebaseAuthRecentLoginRequiredException
import com.google.firebase.auth.GoogleAuthProvider
import io.flutter.plugin.common.MethodChannel

/**
 * Real Android Firebase Spark Authentication (Google Sign-In via Credential Manager).
 * Keeps Guest Mode fully functional when `google-services.json` is not yet configured.
 */
class FirebaseAuthHelper(private val activity: Activity) {

    private fun isFirebaseConfigured(): Boolean {
        return try {
            FirebaseApp.getApps(activity).isNotEmpty()
        } catch (_: Exception) {
            false
        }
    }

    private fun resolveWebClientId(): String? {
        val resId = activity.resources.getIdentifier(
            "default_web_client_id",
            "string",
            activity.packageName
        )
        if (resId == 0) return null
        val value = activity.getString(resId).trim()
        return value.ifEmpty { null }
    }

    fun getCurrentSession(result: MethodChannel.Result) {
        if (!isFirebaseConfigured()) {
            result.success(mapOf("isAuthenticated" to false))
            return
        }
        val user = FirebaseAuth.getInstance().currentUser
        if (user == null) {
            result.success(mapOf("isAuthenticated" to false))
            return
        }
        user.getIdToken(false)
            .addOnSuccessListener { tokenRes ->
                result.success(
                    mapOf(
                        "isAuthenticated" to true,
                        "uid" to user.uid,
                        "displayName" to (user.displayName ?: "RouteWise User"),
                        "idToken" to (tokenRes.token ?: "")
                    )
                )
            }
            .addOnFailureListener {
                result.success(mapOf("isAuthenticated" to false))
            }
    }

    fun signInWithGoogle(result: MethodChannel.Result) {
        if (!isFirebaseConfigured()) {
            result.success(
                mapOf(
                    "success" to false,
                    "error" to "Firebase is not configured yet. Add google-services.json (Spark plan) per docs/firebase-spark-setup.md, or continue in Guest Mode."
                )
            )
            return
        }
        val webClientId = resolveWebClientId()
        if (webClientId == null) {
            result.success(
                mapOf(
                    "success" to false,
                    "error" to "Missing default_web_client_id in Firebase configuration. Enable Google Sign-In in Firebase Console and re-download google-services.json."
                )
            )
            return
        }

        val googleIdOption = GetGoogleIdOption.Builder()
            .setFilterByAuthorizedAccounts(false)
            .setServerClientId(webClientId)
            .build()
        val request = GetCredentialRequest.Builder()
            .addCredentialOption(googleIdOption)
            .build()

        val credentialManager = CredentialManager.create(activity)
        val executor = ContextCompat.getMainExecutor(activity)
        credentialManager.getCredentialAsync(
            context = activity,
            request = request,
            cancellationSignal = CancellationSignal(),
            executor = executor,
            callback = object : CredentialManagerCallback<GetCredentialResponse, GetCredentialException> {
                override fun onResult(response: GetCredentialResponse) {
                    val credential = response.credential
                    if (credential is CustomCredential &&
                        credential.type == GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL
                    ) {
                        val googleCred = GoogleIdTokenCredential.createFrom(credential.data)
                        val firebaseCred = GoogleAuthProvider.getCredential(googleCred.idToken, null)
                        FirebaseAuth.getInstance()
                            .signInWithCredential(firebaseCred)
                            .addOnSuccessListener { authResult ->
                                val user = authResult.user
                                if (user == null) {
                                    result.success(
                                        mapOf(
                                            "success" to false,
                                            "error" to "Firebase sign-in returned no user."
                                        )
                                    )
                                    return@addOnSuccessListener
                                }
                                user.getIdToken(true)
                                    .addOnSuccessListener { tokenRes ->
                                        result.success(
                                            mapOf(
                                                "success" to true,
                                                "uid" to user.uid,
                                                "displayName" to (user.displayName ?: "RouteWise User"),
                                                "idToken" to (tokenRes.token ?: "")
                                            )
                                        )
                                    }
                                    .addOnFailureListener { err ->
                                        result.success(
                                            mapOf(
                                                "success" to false,
                                                "error" to (err.localizedMessage ?: "Failed to fetch Firebase ID token.")
                                            )
                                        )
                                    }
                            }
                            .addOnFailureListener { err ->
                                result.success(
                                    mapOf(
                                        "success" to false,
                                        "error" to (err.localizedMessage ?: "Firebase Google Sign-In failed.")
                                    )
                                )
                            }
                    } else {
                        result.success(
                            mapOf(
                                "success" to false,
                                "error" to "Unexpected credential type returned by Google Sign-In."
                            )
                        )
                    }
                }

                override fun onError(e: GetCredentialException) {
                    val msg = if (e is GetCredentialCancellationException) {
                        "Google Sign-In cancelled."
                    } else {
                        e.localizedMessage ?: "Google Sign-In failed."
                    }
                    result.success(mapOf("success" to false, "error" to msg))
                }
            }
        )
    }

    fun signOut(result: MethodChannel.Result) {
        if (isFirebaseConfigured()) {
            FirebaseAuth.getInstance().signOut()
        }
        val credentialManager = CredentialManager.create(activity)
        val executor = ContextCompat.getMainExecutor(activity)
        credentialManager.clearCredentialStateAsync(
            request = ClearCredentialStateRequest(),
            cancellationSignal = CancellationSignal(),
            executor = executor,
            callback = object : CredentialManagerCallback<Void?, ClearCredentialException> {
                override fun onResult(res: Void?) {
                    result.success(true)
                }

                override fun onError(e: ClearCredentialException) {
                    result.success(true)
                }
            }
        )
    }

    fun deleteAuthAccount(result: MethodChannel.Result) {
        if (!isFirebaseConfigured()) {
            result.success(mapOf("deleted" to true))
            return
        }
        val user = FirebaseAuth.getInstance().currentUser
        if (user == null) {
            result.success(mapOf("deleted" to true))
            return
        }
        user.delete()
            .addOnSuccessListener {
                result.success(mapOf("deleted" to true))
            }
            .addOnFailureListener { err ->
                val needsReauth = err is FirebaseAuthRecentLoginRequiredException
                result.success(
                    mapOf(
                        "deleted" to false,
                        "requiresRecentLogin" to needsReauth,
                        "error" to (err.localizedMessage ?: "Could not delete Firebase identity.")
                    )
                )
            }
    }
}

