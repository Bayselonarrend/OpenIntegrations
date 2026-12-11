use hmac::{Hmac, Mac};
use rsa::pkcs1::DecodeRsaPrivateKey;
use rsa::pkcs1v15::Pkcs1v15Sign;
use rsa::pkcs8::DecodePrivateKey;
use rsa::signature::digest::Digest;
use rsa::sha2::Sha256 as RsaSha256;
use rsa::PrivateKey;
use sha1::Sha1;
use sha1_11::Sha1 as RsaSha1;
use sha2::Sha256;

pub fn hmac_sha1(key: &[u8], data: &[u8]) -> Result<Vec<u8>, String> {
    Hmac::<Sha1>::new_from_slice(key)
        .map_err(|e| format!("Invalid HMAC-SHA1 key: {}", e))
        .and_then(|mut mac| {
            mac.update(data);
            Ok(mac.finalize().into_bytes().to_vec())
        })
}

pub fn hmac_sha256(key: &[u8], data: &[u8]) -> Result<Vec<u8>, String> {
    Hmac::<Sha256>::new_from_slice(key)
        .map_err(|e| format!("Invalid HMAC-SHA256 key: {}", e))
        .and_then(|mut mac| {
            mac.update(data);
            Ok(mac.finalize().into_bytes().to_vec())
        })
}

pub fn load_rsa_key(key_data: &[u8]) -> Result<PrivateKey, String> {
    if let Ok(key) = PrivateKey::from_pkcs1_der(key_data) {
        return Ok(key);
    }

    if let Ok(key) = PrivateKey::from_pkcs8_der(key_data) {
        return Ok(key);
    }

    let pem_str = match std::str::from_utf8(key_data) {
        Ok(s) => s,
        Err(_) => return Err("Invalid key format: not DER or PEM".to_string()),
    };

    if let Ok(key) = PrivateKey::from_pkcs1_pem(pem_str) {
        return Ok(key);
    }

    if let Ok(key) = PrivateKey::from_pkcs8_pem(pem_str) {
        return Ok(key);
    }

    Err("Invalid RSA key format. Expected: PKCS#1/8 PEM or DER".to_string())
}

fn rsa_sign<D>(key: &PrivateKey, data: &[u8]) -> Result<Vec<u8>, String>
where
    D: Digest + rsa::signature::digest::const_oid::AssociatedOid,
{
    let scheme = Pkcs1v15Sign::new::<D>();
    let digest = D::digest(data);
    let signature = key
        .sign(scheme, digest.as_slice())
        .map_err(|e| format!("RSA signing error: {}", e))?;

    Ok(signature)
}
pub fn rsa_sha1(key: &[u8], data: &[u8]) -> Result<Vec<u8>, String> {
    let key = load_rsa_key(key)?;
    rsa_sign::<RsaSha1>(&key, data)
}

pub fn rsa_sha256(key: &[u8], data: &[u8]) -> Result<Vec<u8>, String> {
    let key = load_rsa_key(key)?;
    rsa_sign::<RsaSha256>(&key, data)
}