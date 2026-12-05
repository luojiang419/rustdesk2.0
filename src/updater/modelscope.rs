use crate::hbbs_http::create_http_client_with_url_strict;
use hbb_common::{anyhow::Context, bail, ResultType};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::{
    fs,
    io::{Read, Write},
    os::windows::process::CommandExt,
    path::{Path, PathBuf},
    process::Command,
    sync::Mutex,
    time::{Duration, SystemTime, UNIX_EPOCH},
};

pub const BASE: &str =
    "https://modelscope.cn/models/jiangjiang419/rustdesk2-updates/resolve/master/updates";
pub const SOURCE: &str = "https://modelscope.cn/models/jiangjiang419/rustdesk2-updates/resolve/master/updates/latest.json";
const EXE: &str = "RUSTDESK2.0.exe";
static OPERATION: Mutex<()> = Mutex::new(());
static STATE: Mutex<Option<UpdateInfo>> = Mutex::new(None);

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct Asset {
    pub name: String,
    pub url: String,
    pub size: u64,
    pub sha256: String,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct Manifest {
    pub version: String,
    #[serde(default)]
    pub notes: String,
    pub asset: Asset,
    pub portable: Asset,
}

pub fn version(value: &str) -> ResultType<[u32; 3]> {
    let parts = value
        .split('.')
        .map(str::parse)
        .collect::<Result<Vec<u32>, _>>()?;
    parts
        .try_into()
        .map_err(|_| hbb_common::anyhow::anyhow!("更新版本格式无效"))
}

impl Manifest {
    pub fn validate(&self) -> ResultType<()> {
        version(&self.version)?;
        for (asset, suffix) in [(&self.asset, ".msi"), (&self.portable, "-portable.zip")] {
            let name = format!("RUSTDESK2.0-{}-windows-x64{suffix}", self.version);
            if asset.name != name
                || asset.url != format!("{BASE}/releases/{}/{name}", self.version)
                || asset.size == 0
                || asset.sha256.len() != 64
                || !asset.sha256.bytes().all(|b| b.is_ascii_hexdigit())
            {
                bail!("RUSTDESK2.0 更新清单或安装包信息无效");
            }
        }
        Ok(())
    }

    fn selected(&self, kind: &str) -> &Asset {
        if kind == "msi" {
            &self.asset
        } else {
            &self.portable
        }
    }
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct UpdateInfo {
    current_version: String,
    latest_version: String,
    available: bool,
    downloaded: bool,
    notes: String,
    phase: String,
    message: String,
    downloaded_size: u64,
    total_size: u64,
    kind: String,
    source: &'static str,
    last_result: Option<serde_json::Value>,
}

fn directory() -> ResultType<PathBuf> {
    let path = PathBuf::from(std::env::var_os("LOCALAPPDATA").context("无法定位更新目录")?)
        .join("RUSTDESK2.0")
        .join("updates");
    fs::create_dir_all(&path)?;
    Ok(path)
}

fn update_kind() -> ResultType<&'static str> {
    let exe = std::env::current_exe()?;
    let installed_exe = crate::platform::get_install_info().3;
    Ok(
        if exe.to_string_lossy().eq_ignore_ascii_case(&installed_exe)
            && crate::platform::is_msi_installed()?
        {
            "msi"
        } else {
            "portable"
        },
    )
}

fn initial_info() -> ResultType<UpdateInfo> {
    let result = directory()?.join("last-result.json");
    let last_result = if result.is_file() {
        Some(serde_json::from_slice(&fs::read(result)?)?)
    } else {
        None
    };
    Ok(UpdateInfo {
        current_version: crate::VERSION.into(),
        latest_version: String::new(),
        available: false,
        downloaded: false,
        notes: String::new(),
        phase: "idle".into(),
        message: "尚未检查更新".into(),
        downloaded_size: 0,
        total_size: 0,
        kind: update_kind()?.into(),
        source: SOURCE,
        last_result,
    })
}

fn info() -> ResultType<UpdateInfo> {
    let mut state = STATE.lock().unwrap();
    if state.is_none() {
        *state = Some(initial_info()?);
    }
    state.as_ref().cloned().context("更新状态未初始化")
}

fn set_info(value: UpdateInfo) {
    *STATE.lock().unwrap() = Some(value);
}

fn save_json(path: &Path, value: &impl Serialize) -> ResultType<()> {
    fs::write(path, serde_json::to_vec_pretty(value)?)?;
    Ok(())
}

fn prepared(dir: &Path, expected: &str) -> ResultType<Manifest> {
    version(expected)?;
    let manifest: Manifest =
        serde_json::from_slice(&fs::read(dir.join(format!("prepared-{expected}.json")))?)?;
    manifest.validate()?;
    if manifest.version != expected || version(expected)? <= version(crate::VERSION)? {
        bail!("没有可安装的新版本，请重新检查更新");
    }
    Ok(manifest)
}

fn verified(path: &Path, asset: &Asset) -> ResultType<bool> {
    if !path.is_file() || fs::metadata(path)?.len() != asset.size {
        return Ok(false);
    }
    let digest = crate::update_hash::sha256_reader_hex(&mut fs::File::open(path)?)?;
    Ok(digest.eq_ignore_ascii_case(&asset.sha256))
}

fn check() -> ResultType<UpdateInfo> {
    let mut current = info()?;
    current.phase = "checking".into();
    current.message = "正在检查魔塔更新".into();
    set_info(current.clone());
    let nonce = SystemTime::now().duration_since(UNIX_EPOCH)?.as_millis();
    let manifest: Manifest = create_http_client_with_url_strict(SOURCE)?
        .get(SOURCE)
        .header("User-Agent", "RUSTDESK2.0")
        .query(&[("check", nonce.to_string())])
        .header("Cache-Control", "no-cache")
        .timeout(Duration::from_secs(30))
        .send()
        .context("暂时无法连接魔塔更新源，请稍后重试")?
        .error_for_status()
        .context("魔塔更新源暂时不可用，请稍后重试")?
        .json()
        .context("更新清单格式有误，请稍后重试")?;
    manifest.validate()?;
    let available = version(&manifest.version)? > version(crate::VERSION)?;
    let dir = directory()?;
    let asset = manifest.selected(&current.kind);
    let downloaded = available && verified(&dir.join(&asset.name), asset)?;
    if available {
        save_json(
            &dir.join(format!("prepared-{}.json", manifest.version)),
            &manifest,
        )?;
    }
    current.latest_version = manifest.version;
    current.notes = manifest.notes;
    current.available = available;
    current.downloaded = downloaded;
    current.phase = if downloaded { "ready" } else { "checked" }.into();
    current.message = if !available {
        "已是最新版本"
    } else if downloaded {
        "更新已下载并校验，可以安装"
    } else {
        "发现新版本"
    }
    .into();
    set_info(current.clone());
    Ok(current)
}

fn download(expected: &str) -> ResultType<UpdateInfo> {
    let dir = directory()?;
    let manifest = prepared(&dir, expected)?;
    let mut current = info()?;
    let asset = manifest.selected(&current.kind);
    let target = dir.join(&asset.name);
    current.latest_version = manifest.version.clone();
    current.notes = manifest.notes.clone();
    current.available = true;
    current.phase = "downloading".into();
    current.message = "正在下载更新".into();
    current.total_size = asset.size;
    current.downloaded_size = 0;
    set_info(current.clone());
    if !verified(&target, asset)? {
        let part = target.with_extension("part");
        let mut response = create_http_client_with_url_strict(&asset.url)?
            .get(&asset.url)
            .header("User-Agent", "RUSTDESK2.0")
            .timeout(Duration::from_secs(600))
            .send()
            .context("更新包下载失败，请重试")?
            .error_for_status()
            .context("暂时无法下载更新包，请稍后重试")?;
        let mut output = fs::File::create(&part)?;
        let mut hash = Sha256::new();
        let mut buffer = [0u8; 65536];
        loop {
            let count = response.read(&mut buffer)?;
            if count == 0 {
                break;
            }
            output.write_all(&buffer[..count])?;
            hash.update(&buffer[..count]);
            current.downloaded_size += count as u64;
            set_info(current.clone());
        }
        output.flush()?;
        drop(output);
        if current.downloaded_size != asset.size
            || !format!("{:x}", hash.finalize()).eq_ignore_ascii_case(&asset.sha256)
        {
            bail!("更新包大小或 SHA-256 校验失败，请重新下载");
        }
        if target.is_file() {
            fs::remove_file(&target)?;
        }
        fs::rename(&part, &target)?;
    }
    current.downloaded_size = asset.size;
    current.downloaded = true;
    current.phase = "ready".into();
    current.message = "更新已下载并校验，可以安装".into();
    set_info(current.clone());
    Ok(current)
}

fn install(expected: &str) -> ResultType<UpdateInfo> {
    if !super::has_no_active_conns() {
        bail!("请先结束远程会话，再安装更新");
    }
    let dir = directory()?;
    let manifest = prepared(&dir, expected)?;
    let mut current = info()?;
    let asset = manifest.selected(&current.kind);
    let package = dir.join(&asset.name);
    if !verified(&package, asset)? {
        bail!("请先下载并校验更新");
    }
    let exe = std::env::current_exe()?;
    let root = exe.parent().context("无法定位程序目录")?;
    let session = serde_json::json!({
        "root": root, "exe": EXE, "package": package,
        "version": expected, "sha256": asset.sha256, "size": asset.size,
        "kind": current.kind, "oldPid": std::process::id(),
        "result": dir.join("last-result.json"),
    });
    let session_path = dir.join(format!("session-{expected}.json"));
    save_json(&session_path, &session)?;
    let script = dir.join("apply-update.ps1");
    let script_bytes = [
        &[0xEF, 0xBB, 0xBF][..],
        &include_bytes!("../../res/installer/windows/apply-update.ps1")[..],
    ]
    .concat();
    fs::write(&script, script_bytes)?;
    Command::new("powershell.exe")
        // Let Windows PowerShell load its own modules when launched from pwsh.
        .env_remove("PSModulePath")
        .creation_flags(0x08000000)
        .args([
            "-NoProfile",
            "-NonInteractive",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
        ])
        .arg(&script)
        .arg("-SessionPath")
        .arg(session_path)
        .spawn()?;
    current.phase = "installing".into();
    current.message = "正在退出并安装更新，完成后自动重新打开".into();
    set_info(current.clone());
    std::thread::spawn(|| {
        std::thread::sleep(Duration::from_millis(600));
        std::process::exit(0);
    });
    Ok(current)
}

pub fn dispatch(action: &str) -> String {
    let result = (|| -> ResultType<UpdateInfo> {
        if action == "status" {
            return info();
        }
        let _operation = OPERATION
            .try_lock()
            .map_err(|_| hbb_common::anyhow::anyhow!("正在处理更新，请稍后重试"))?;
        if action == "check" {
            check()
        } else if let Some(v) = action.strip_prefix("download-") {
            download(v)
        } else if let Some(v) = action.strip_prefix("install-") {
            install(v)
        } else {
            bail!("未知更新操作");
        }
    })();
    match result.and_then(|value| Ok(serde_json::to_string(&value)?)) {
        Ok(json) => json,
        Err(error) => {
            hbb_common::log::warn!("RUSTDESK2.0 update failed: {error:#}");
            let message = error.to_string();
            if let Some(state) = STATE.lock().unwrap().as_mut() {
                state.phase = "error".into();
                state.message = message.clone();
            }
            serde_json::json!({"error":message}).to_string()
        }
    }
}

#[cfg(test)]
mod tests;
