package main

import (
	"archive/tar"
	"compress/gzip"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"net/http"
	"os"
	"path"
	"path/filepath"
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
	file, err := os.Open(archive)
	if err != nil {
		return err
	}
	defer file.Close()
	compressed, err := gzip.NewReader(archiveReader{ctx, file})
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
		if count >= 50_000 || header.Size > (16<<30)-total {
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
			_, copyErr := io.Copy(out, reader)
			if err := errors.Join(copyErr, out.Close()); err != nil {
				return err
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

func windowsArchivePath(name string) bool {
	for part := range strings.SplitSeq(name, "/") {
		if strings.HasSuffix(part, ".") || strings.HasSuffix(part, " ") {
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
