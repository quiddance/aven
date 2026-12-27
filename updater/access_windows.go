package main

import (
	"context"
	"crypto/sha256"
	"errors"
	"io"
	"io/fs"
	"maps"
	"os"
	"path/filepath"
	"unsafe"

	"golang.org/x/sys/windows"
)

// Keep in sync with platforms/windows/install_access.ps1. Only the new
// candidate gets these two inheritable read/execute grants. Never rewrite
// an existing ACL, including the parent, current app or recovery directory.
const (
	installCapability  = "S-1-15-3-1024-3424233489-972189580-2057154623-747635277-1604371224-316187997-3786583170-1043257646"
	installCapability2 = "S-1-15-3-1024-2302894289-466761758-1166120688-1039016420-2430351297-4240214049-4028510897-3317428798"
	installDACL        = "D:(A;OICI;0x1200a9;;;" + installCapability + ")(A;OICI;0x1200a9;;;" + installCapability2 + ")"
)

var errAccess = errors.New("Aven could not verify Windows sandbox access for the update. Check installation permissions and try again.")

func createCandidate(path string) error {
	name, err := windows.UTF16PtrFromString(path)
	if err != nil {
		return errAccess
	}
	// A private staging parent can have no inheritable ACE for its owner.
	// Give only the installing user Modify on the new tree so extraction,
	// rename and cleanup work even in such a directory.
	user, err := windows.GetCurrentProcessToken().GetTokenUser()
	if err != nil || user.User.Sid.String() == "" {
		return errAccess
	}
	descriptor, err := windows.SecurityDescriptorFromString(installDACL +
		"(A;OICI;0x1301bf;;;" + user.User.Sid.String() + ")")
	if err != nil {
		return errAccess
	}
	attributes := windows.SecurityAttributes{SecurityDescriptor: descriptor}
	attributes.Length = uint32(unsafe.Sizeof(attributes))
	if windows.CreateDirectory(name, &attributes) != nil {
		return errAccess
	}
	return nil
}

func checkInstallAccess(handle windows.Handle, directory bool) error {
	descriptor, err := windows.GetSecurityInfo(handle, windows.SE_FILE_OBJECT, windows.DACL_SECURITY_INFORMATION)
	if err != nil {
		return errAccess
	}
	acl, _, err := descriptor.DACL()
	if err != nil || acl == nil {
		return errAccess
	}
	var first, second bool
	for i := uint32(0); i < uint32(acl.AceCount); i++ {
		var ace *windows.ACCESS_ALLOWED_ACE
		if windows.GetAce(acl, i, &ace) != nil {
			return errAccess
		}
		if ace.Header.AceType != windows.ACCESS_ALLOWED_ACE_TYPE && ace.Header.AceType != windows.ACCESS_DENIED_ACE_TYPE {
			continue
		}
		// Both basic allow and deny ACEs store the variable-length SID here.
		sid := (*windows.SID)(unsafe.Pointer(&ace.SidStart)).String()
		if sid != installCapability && sid != installCapability2 {
			continue
		}
		flags := ace.Header.AceFlags
		const inherit = windows.OBJECT_INHERIT_ACE | windows.CONTAINER_INHERIT_ACE
		if ace.Header.AceType != windows.ACCESS_ALLOWED_ACE_TYPE ||
			ace.Mask != windows.FILE_GENERIC_READ|windows.FILE_GENERIC_EXECUTE ||
			flags&(windows.INHERIT_ONLY_ACE|windows.NO_PROPAGATE_INHERIT_ACE) != 0 ||
			(directory && flags&inherit != inherit) {
			return errAccess
		}
		first = first || sid == installCapability
		second = second || sid == installCapability2
	}
	if !first || !second {
		return errAccess
	}
	return nil
}

type stagedEntry struct {
	volume, high, low uint32
	directory         bool
	sum               [sha256.Size]byte
}

func inspectEntry(ctx context.Context, path string, directory bool) (stagedEntry, error) {
	name, err := windows.UTF16PtrFromString(path)
	if err != nil {
		return stagedEntry{}, errAccess
	}
	handle, err := windows.CreateFile(name, windows.GENERIC_READ, windows.FILE_SHARE_READ, nil, windows.OPEN_EXISTING,
		windows.FILE_FLAG_BACKUP_SEMANTICS|windows.FILE_FLAG_OPEN_REPARSE_POINT, 0)
	if err != nil {
		return stagedEntry{}, errAccess
	}
	file := os.NewFile(uintptr(handle), path)
	defer file.Close()
	var info windows.ByHandleFileInformation
	if windows.GetFileInformationByHandle(handle, &info) != nil ||
		info.FileAttributes&windows.FILE_ATTRIBUTE_REPARSE_POINT != 0 ||
		(info.FileAttributes&windows.FILE_ATTRIBUTE_DIRECTORY != 0) != directory ||
		(!directory && info.NumberOfLinks != 1) || checkInstallAccess(handle, directory) != nil {
		return stagedEntry{}, errAccess
	}
	entry := stagedEntry{volume: info.VolumeSerialNumber, high: info.FileIndexHigh, low: info.FileIndexLow, directory: directory}
	if !directory {
		hash := sha256.New()
		if _, err := io.Copy(hash, archiveReader{ctx, file}); err != nil {
			return stagedEntry{}, errAccess
		}
		copy(entry.sum[:], hash.Sum(nil))
	}
	return entry, nil
}

func inspectCandidate(ctx context.Context, root string) (map[string]stagedEntry, error) {
	entries := make(map[string]stagedEntry)
	err := filepath.WalkDir(root, func(path string, d fs.DirEntry, walkErr error) error {
		if walkErr != nil || ctx.Err() != nil || (!d.IsDir() && !d.Type().IsRegular()) {
			return errAccess
		}
		name, err := filepath.Rel(root, path)
		if err != nil {
			return errAccess
		}
		entries[name], err = inspectEntry(ctx, path, d.IsDir())
		return err
	})
	if err != nil {
		return nil, err
	}
	for _, name := range []string{"chrome.dll", "icudtl.dat", "resources.pak", "locales"} {
		if entry, ok := entries[name]; !ok || entry.directory != (name == "locales") {
			return nil, errors.New("The Windows update is missing required browser files. Try checking for updates again.")
		}
	}
	return entries, nil
}

func candidateVerifier(ctx context.Context, root string, files archiveContents) (verifyCandidate, error) {
	expected, err := inspectCandidate(ctx, root)
	if err != nil {
		return nil, err
	}
	// Bind the first file-ID snapshot to bytes streamed from the verified
	// archive, including the absence of any unexpected executable or DLL.
	observed := make(archiveContents)
	for name, entry := range expected {
		if !entry.directory {
			observed[name] = entry.sum
		}
	}
	if !maps.Equal(observed, files) {
		return nil, errors.New("The staged files do not match the update. Check for updates again.")
	}
	return func(path string) error {
		current, err := inspectCandidate(context.Background(), path)
		if err != nil {
			return err
		}
		if !maps.Equal(current, expected) {
			return errors.New("The staged update changed. Check for updates again.")
		}
		return nil
	}, nil
}

// os.Rename on Windows can replace a file with a directory. Installation
// and rollback both require a vacant destination, even after verification.
func moveInstallation(from, to string) error {
	src, err := windows.UTF16PtrFromString(from)
	if err != nil {
		return err
	}
	dst, err := windows.UTF16PtrFromString(to)
	if err != nil {
		return err
	}
	if err := windows.MoveFileEx(src, dst, 0); err != nil {
		return &os.LinkError{Op: "rename", Old: from, New: to, Err: err}
	}
	return nil
}
