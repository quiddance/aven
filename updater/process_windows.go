package main

import (
	"context"
	"errors"
	"syscall"
)

func waitForExit(ctx context.Context, pid int) error {
	handle, err := syscall.OpenProcess(syscall.SYNCHRONIZE, false, uint32(pid))
	if errors.Is(err, syscall.Errno(87)) { // ERROR_INVALID_PARAMETER: process already exited.
		return nil
	}
	if err != nil {
		return err
	}
	defer syscall.CloseHandle(handle)
	for ctx.Err() == nil {
		result, err := syscall.WaitForSingleObject(handle, 100)
		if err != nil {
			return err
		}
		if result == syscall.WAIT_OBJECT_0 {
			return nil
		}
	}
	return ctx.Err()
}
