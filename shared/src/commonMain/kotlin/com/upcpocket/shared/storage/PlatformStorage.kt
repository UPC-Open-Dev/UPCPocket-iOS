package com.upcpocket.shared.storage

import kotlinx.io.files.Path

internal expect fun protectLocalStorageDirectory(path: Path)
internal expect fun protectLocalStorageFile(path: Path)
