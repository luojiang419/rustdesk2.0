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
    static ref PASSWORD: RwLock<String> =
        RwLock::new(load_or_generate(&Config::path(FILE_NAME)));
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

fn save_password(path: &Path, password: &str) {
    if let Err(error) = save(path, password) {
        log::error!("Failed to save the temporary password: {error}");
    }
}

fn load_or_generate(path: &Path) -> String {
    match load(path) {
        Ok(password) => password,
        Err(error)
            if error.downcast_ref::<std::io::Error>().map(|e| e.kind())
                == Some(ErrorKind::NotFound) =>
        {
            let password = password_security::temporary_password();
            save_password(path, &password);
            password
        }
        Err(error) => {
            log::error!("Failed to read the temporary password: {error}");
            password_security::temporary_password()
        }
    }
}

pub fn temporary_password() -> String {
    PASSWORD.read().unwrap().clone()
}

pub fn load_temporary_password() {
    lazy_static::initialize(&PASSWORD);
}

pub fn update_temporary_password() {
    if let Err(error) = set_remote_code(String::new()) {
        log::error!("Failed to refresh the remote code: {error}");
    }
}

pub fn set_remote_code(mut value: String) -> ResultType<String> {
    if value.is_empty() {
        password_security::update_temporary_password();
        value = password_security::temporary_password();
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
    fn temporary_password_survives_reload_and_saves_rotation() -> ResultType<()> {
        let dir = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        let path = dir.join(FILE_NAME);
        let initial = load_or_generate(&path);
        let reloaded = load(&path);
        let rotated = "  自定义远程码  ";
        save(&path, rotated)?;
        let after_rotation = load_or_generate(&path);
        let raw = std::fs::read_to_string(&path)?;
        std::fs::remove_file(path)?;
        std::fs::remove_dir(dir)?;

        assert!(!initial.is_empty());
        assert_eq!(reloaded?, initial);
        assert_eq!(after_rotation, rotated);
        assert!(!raw.contains(rotated));
        Ok(())
    }
}
