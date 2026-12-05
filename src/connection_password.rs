use hbb_common::{
    anyhow::anyhow,
    config::{store_path, Config},
    log, password_security,
    sodiumoxide::base64,
    ResultType,
};
use serde_derive::{Deserialize, Serialize};
use std::{io::ErrorKind, path::Path, sync::RwLock};

pub(crate) const FILE_NAME: &str = "temporary-password.toml";
pub(crate) const OPTION_REMOTE_CODE: &str = "remote-code";

#[derive(Serialize, Deserialize)]
struct StoredPassword {
    ciphertext: String,
}

lazy_static::lazy_static! {
    static ref PASSWORD: RwLock<String> = RwLock::new(
        load_remote_code(&Config::path(FILE_NAME)).unwrap_or_else(|error| {
            log::error!("Failed to initialize the remote code: {error}");
            String::new()
        })
    );
}

fn load(path: &Path) -> ResultType<String> {
    let file = std::fs::read_to_string(path)?;
    let stored: StoredPassword = hbb_common::toml::from_str(&file)?;
    let ciphertext = base64::decode(&stored.ciphertext, base64::Variant::Original)
        .map_err(|_| anyhow!("Invalid temporary password encoding"))?;
    let password = password_security::symmetric_crypt(&ciphertext, false)
        .map_err(|_| anyhow!("Could not decrypt the temporary password"))?;
    Ok(String::from_utf8(password)?)
}

fn save(path: &Path, password: &str) -> ResultType<()> {
    let ciphertext = password_security::symmetric_crypt(password.as_bytes(), true)
        .map_err(|_| anyhow!("Could not encrypt the temporary password"))?;
    store_path(
        path.to_owned(),
        StoredPassword {
            ciphertext: base64::encode(&ciphertext, base64::Variant::Original),
        },
    )
}

fn load_remote_code(path: &Path) -> ResultType<String> {
    match load(path) {
        Ok(password) if !password.is_empty() => return Ok(password),
        Ok(_) => {}
        Err(error)
            if error.downcast_ref::<std::io::Error>().map(|e| e.kind())
                == Some(ErrorKind::NotFound) => {}
        Err(error) => return Err(error),
    }
    let password = Config::get_auto_numeric_password(6);
    save(path, &password)?;
    Ok(password)
}

pub fn temporary_password() -> String {
    PASSWORD.read().unwrap().clone()
}

pub fn load_temporary_password() {
    lazy_static::initialize(&PASSWORD);
}

pub fn set_remote_code(value: String) -> ResultType<String> {
    if value.is_empty() {
        return Err(anyhow!("The remote code is empty"));
    }
    let mut password = PASSWORD.write().unwrap();
    save(&Config::path(FILE_NAME), &value)?;
    *password = value;
    Ok(password.clone())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn remote_code_is_generated_once_then_preserves_user_edits() -> ResultType<()> {
        let dir = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        let path = dir.join(FILE_NAME);
        let first = load_remote_code(&path)?;
        assert_eq!(first.len(), 6);
        assert!(first.bytes().all(|b| b.is_ascii_digit()));
        assert_eq!(load_remote_code(&path)?, first);
        assert!(set_remote_code(String::new()).is_err());
        for code in ["1", "1234", "  自定义远程码  "] {
            save(&path, code)?;
            assert_eq!(load_remote_code(&path)?, code);
            assert!(!std::fs::read_to_string(&path)?.contains(&format!("\"{code}\"")));
        }
        std::fs::remove_file(path)?;
        std::fs::remove_dir(dir)?;
        Ok(())
    }
}
