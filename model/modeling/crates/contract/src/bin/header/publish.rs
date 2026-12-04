//! Publish the role headers together, retaining the old files until all replacements succeed.

use super::HeaderSet;
use std::{fs, io, path::Path};

/// Replaces the generated headers while preserving the previous set on error.
pub fn publish(directory: &Path, headers: &HeaderSet) -> io::Result<()> {
    fs::create_dir_all(directory)?;
    let stage = directory.join(".pdma-header-stage");
    // Exclusive ownership also prevents concurrent exporters from mixing generations.
    fs::create_dir(&stage)?;
    let backups = stage.join("previous");
    let mut retain_backups = false;
    let result = (|| {
        fs::create_dir(&backups)?;
        for (name, bytes) in headers {
            let target = directory.join(name);
            match fs::symlink_metadata(&target) {
                Ok(metadata) if metadata.is_file() => {
                    // Replacing by rename must honor the existing file's write permissions.
                    fs::OpenOptions::new().write(true).open(&target)?;
                    fs::hard_link(&target, backups.join(name))?;
                    fs::write(stage.join(name), bytes)?;
                    fs::set_permissions(stage.join(name), metadata.permissions())?;
                }
                Ok(_) => {
                    return Err(io::Error::other(format!(
                        "Invalid header destination {}",
                        target.display()
                    )));
                }
                Err(error) if error.kind() == io::ErrorKind::NotFound => {
                    fs::write(stage.join(name), bytes)?;
                }
                Err(error) => return Err(error),
            }
        }
        for (index, (name, _)) in headers.iter().enumerate() {
            if let Err(error) = fs::rename(stage.join(name), directory.join(name)) {
                for (previous, _) in headers.iter().take(index).rev() {
                    let backup = backups.join(previous);
                    let target = directory.join(previous);
                    let restore = if backup.exists() {
                        fs::rename(backup, target)
                    } else {
                        fs::remove_file(target)
                    };
                    if let Err(restore_error) = restore {
                        retain_backups = true;
                        return Err(io::Error::other(format!(
                            "Header publication failed ({error}); recovery files in {} ({restore_error})",
                            stage.display()
                        )));
                    }
                }
                return Err(error);
            }
        }
        Ok(())
    })();
    if !retain_backups {
        fs::remove_dir_all(stage)?;
    }
    result
}
