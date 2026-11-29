use super::*;

fn fixture(version: &str, bytes: &[u8]) -> Manifest {
    let asset = |suffix: &str| {
        let name = format!("RUSTDESK2.0-{version}-windows-x64{suffix}");
        Asset {
            url: format!("{BASE}/releases/{version}/{name}"),
            name,
            size: bytes.len() as u64,
            sha256: format!("{:x}", Sha256::digest(bytes)),
        }
    };
    Manifest {
        version: version.into(),
        notes: "完整累计更新".into(),
        asset: asset(".msi"),
        portable: asset("-portable.zip"),
    }
}

#[test]
fn compares_versions_numerically() {
    assert!(version("1.5.10").unwrap() > version("1.5.9").unwrap());
    assert!(version("1.5.4").unwrap() > version("1.5.3").unwrap());
    for invalid in ["", "../1.5.4", "1.5", "v1.5.4", "1.5.4/", "1.5.4.1"] {
        assert!(version(invalid).is_err(), "{invalid}");
    }
}

#[test]
fn selects_msi_and_portable_assets_from_the_independent_source() {
    let manifest = fixture("1.5.4", b"package");
    manifest.validate().unwrap();
    assert!(manifest.selected("msi").name.ends_with(".msi"));
    assert!(manifest
        .selected("portable")
        .name
        .ends_with("-portable.zip"));
    let mut changed = manifest.clone();
    changed.portable.url =
        "https://github.com/rustdesk/rustdesk/releases/download/1.5.4/rustdesk.exe".into();
    assert!(changed.validate().is_err());
    changed = manifest;
    changed.asset.sha256 = "invalid".into();
    assert!(changed.validate().is_err());
}

#[test]
fn cached_download_requires_both_size_and_sha256() {
    let dir = tempfile_dir("hash");
    let manifest = fixture("9.9.9", b"complete");
    let path = dir.join(&manifest.portable.name);
    assert!(!verified(&path, &manifest.portable).unwrap());
    fs::write(&path, b"complete").unwrap();
    assert!(verified(&path, &manifest.portable).unwrap());
    fs::write(&path, b"modified").unwrap();
    assert!(!verified(&path, &manifest.portable).unwrap());
    fs::write(&path, b"short").unwrap();
    assert!(!verified(&path, &manifest.portable).unwrap());
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn prepared_version_stays_selected_when_latest_changes() {
    let dir = tempfile_dir("prepared");
    let chosen = fixture("9.9.8", b"chosen");
    save_json(&dir.join("prepared-9.9.8.json"), &chosen).unwrap();
    save_json(
        &dir.join("prepared-9.9.9.json"),
        &fixture("9.9.9", b"latest"),
    )
    .unwrap();
    assert_eq!(
        prepared(&dir, "9.9.8").unwrap().portable.sha256,
        chosen.portable.sha256
    );
    assert!(prepared(&dir, crate::VERSION).is_err());
    fs::remove_dir_all(dir).unwrap();
}

fn tempfile_dir(label: &str) -> PathBuf {
    let path =
        std::env::temp_dir().join(format!("rustdesk2-update-{}-{label}", std::process::id()));
    fs::create_dir_all(&path).unwrap();
    path
}

#[test]
#[ignore = "connects to the published ModelScope channel and downloads the real package"]
fn public_update_check_and_download() {
    let checked: serde_json::Value = serde_json::from_str(&dispatch("check")).unwrap();
    assert!(checked.get("error").is_none(), "{checked}");
    assert_eq!(
        checked["available"], true,
        "Run with the previous-version test binary"
    );
    let latest = checked["latestVersion"].as_str().unwrap();
    let downloaded: serde_json::Value =
        serde_json::from_str(&dispatch(&format!("download-{latest}"))).unwrap();
    assert_eq!(downloaded["downloaded"], true, "{downloaded}");
    assert_eq!(downloaded["phase"], "ready");
    println!("{}", serde_json::to_string_pretty(&downloaded).unwrap());
}
