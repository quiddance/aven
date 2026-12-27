package main

import (
	"archive/tar"
	"compress/gzip"
	"context"
	"crypto/sha256"
	_ "embed"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"net/http"
	"os"
	"path"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
)

func download(ctx context.Context, client *http.Client, item artifact, destination string) error {
	response, err := fetch(ctx, client, item.URL)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	if response.ContentLength >= 0 && response.ContentLength != item.Size {
		return errors.New("update download has the wrong size")
	}
	file, err := os.OpenFile(destination, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if err != nil {
		return err
	}
	hash := sha256.New()
	size, copyErr := io.Copy(io.MultiWriter(file, hash), io.LimitReader(response.Body, item.Size+1))
	if err := errors.Join(copyErr, file.Close()); err != nil {
		return err
	}
	if size != item.Size || !strings.EqualFold(hex.EncodeToString(hash.Sum(nil)), item.SHA256) {
		return errors.New("update download failed integrity verification")
	}
	return nil
}

func unpack(ctx context.Context, archive, destination string) error {
	return unpackFiles(ctx, archive, destination, nil, nil)
}

type archiveContents map[string][sha256.Size]byte

func unpackFiles(ctx context.Context, archive, destination string, files archiveContents, item *artifact) error {
	file, err := os.Open(archive)
	if err != nil {
		return err
	}
	defer file.Close()
	// Download closes its file before extraction. Authenticate the exact
	// compressed stream that supplies the candidate, including any bytes
	// following the tar end marker, before accepting the staged contents.
	var source io.Reader = archiveReader{ctx, file}
	hash := sha256.New()
	var limited *io.LimitedReader
	if item != nil {
		limited = &io.LimitedReader{R: source, N: item.Size + 1}
		source = io.TeeReader(limited, hash)
	}
	compressed, err := gzip.NewReader(source)
	if err != nil {
		return err
	}
	defer compressed.Close()
	reader := tar.NewReader(compressed)
	type symlink struct{ path, target string }
	var links []symlink
	var total int64
	for count := 0; ; count++ {
		if err := ctx.Err(); err != nil {
			return err
		}
		header, err := reader.Next()
		if err == io.EOF {
			break
		}
		if err != nil {
			return err
		}
		if count >= 50_000 || header.Size < 0 || header.Size > (16<<30)-total {
			return errors.New("update archive exceeds its extraction limit")
		}
		total += header.Size
		name := strings.TrimSuffix(header.Name, "/")
		local, err := filepath.Localize(name)
		if err != nil || name == "." || strings.ContainsAny(name, `\:`) ||
			(runtime.GOOS == "windows" && !windowsArchivePath(name)) {
			return fmt.Errorf("unsafe update archive path %q", header.Name)
		}
		target := filepath.Join(destination, local)
		if err := os.MkdirAll(filepath.Dir(target), 0o755); err != nil {
			return err
		}
		switch header.Typeflag {
		case tar.TypeDir:
			if err := os.MkdirAll(target, 0o755); err != nil {
				return err
			}
		case tar.TypeReg:
			mode := fs.FileMode(0o644 | header.Mode&0o111)
			out, err := os.OpenFile(target, os.O_WRONLY|os.O_CREATE|os.O_EXCL, mode)
			if err != nil {
				return err
			}
			var writer io.Writer = out
			fileHash := sha256.New()
			if files != nil {
				writer = io.MultiWriter(out, fileHash)
			}
			_, copyErr := io.CopyN(writer, reader, header.Size)
			if err := errors.Join(copyErr, out.Close()); err != nil {
				return err
			}
			if files != nil {
				files[local] = [sha256.Size]byte(fileHash.Sum(nil))
			}
		case tar.TypeSymlink:
			link := header.Linkname
			if runtime.GOOS == "windows" || link == "" || path.IsAbs(link) || strings.ContainsAny(link, `\:`) ||
				!fs.ValidPath(path.Join(path.Dir(name), link)) {
				return fmt.Errorf("unsafe update archive link %q", header.Name)
			}
			// Regular files never traverse links supplied by the archive.
			links = append(links, symlink{target, filepath.FromSlash(link)})
		default:
			return fmt.Errorf("unsupported update archive entry %q", header.Name)
		}
	}
	if item != nil {
		// The remaining budget includes one extra byte to detect oversized input.
		if _, err := io.CopyN(io.Discard, source, limited.N); err != nil && err != io.EOF {
			return err
		}
		if limited.N != 1 || !strings.EqualFold(hex.EncodeToString(hash.Sum(nil)), item.SHA256) {
			return errors.New("update archive changed after download")
		}
	}
	if len(links) == 0 {
		return nil
	}
	canonicalDestination, err := filepath.EvalSymlinks(destination)
	if err != nil {
		return err
	}
	for _, link := range links {
		if err := os.Symlink(link.target, link.path); err != nil {
			return err
		}
	}
	for _, link := range links {
		resolved, err := filepath.EvalSymlinks(link.path)
		if err != nil {
			return err
		}
		relative, err := filepath.Rel(canonicalDestination, resolved)
		if err != nil || !filepath.IsLocal(relative) {
			return fmt.Errorf("update archive link escapes the installation: %q", link.path)
		}
	}
	return nil
}

// As in platforms/windows/install_access.ps1, keep browser data out of
// directories that receive the two app-code capability grants.
//
//go:embed windows_browser_data.regex
var browserDataPattern string

var windowsBrowserData = regexp.MustCompile(strings.TrimSpace(browserDataPattern))

func windowsArchivePath(name string) bool {
	for part := range strings.SplitSeq(name, "/") {
		if strings.HasSuffix(part, ".") || strings.HasSuffix(part, " ") || windowsBrowserData.MatchString(part) {
			return false
		}
	}
	return true
}

type archiveReader struct {
	context context.Context
	file    io.Reader
}

func (reader archiveReader) Read(buffer []byte) (int, error) {
	if err := reader.context.Err(); err != nil {
		return 0, err
	}
	return reader.file.Read(buffer)
}
