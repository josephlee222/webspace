// Command wsd is the 3D Webspace server.
//
//	wsd serve --dir ./spaces --listen :8080
//	wsd validate samples/plaza
//	wsd version
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/josephlee222/webspace/server/internal/space"
	"github.com/josephlee222/webspace/server/internal/static"
)

// version is set at build time with -ldflags "-X main.version=...".
var version = "0.1.0-dev"

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}

func run(args []string, stdout, stderr io.Writer) int {
	if len(args) == 0 {
		usage(stderr)
		return 2
	}
	switch args[0] {
	case "serve":
		return serve(args[1:], stderr)
	case "validate":
		return validate(args[1:], stdout, stderr)
	case "version", "--version", "-v":
		fmt.Fprintln(stdout, "wsd", version)
		return 0
	case "help", "--help", "-h":
		usage(stdout)
		return 0
	default:
		fmt.Fprintf(stderr, "wsd: unknown command %q\n", args[0])
		usage(stderr)
		return 2
	}
}

func usage(w io.Writer) {
	fmt.Fprint(w, `Usage:
  wsd serve [--dir PATH] [--listen ADDR]   serve space folders
  wsd validate DIR...                      check space folders (space.json + scene)
  wsd version                              print the version
`)
}

func serve(args []string, stderr io.Writer) int {
	fl := flag.NewFlagSet("serve", flag.ContinueOnError)
	fl.SetOutput(stderr)
	dir := fl.String("dir", "./spaces", "folder that holds the space folders")
	listen := fl.String("listen", ":8080", "address to listen on")
	if err := fl.Parse(args); err != nil {
		return 2
	}

	log := slog.New(slog.NewTextHandler(stderr, nil))

	h, err := static.New(*dir)
	if err != nil {
		log.Error("cannot open spaces folder", "dir", *dir, "err", err)
		return 1
	}
	defer h.Close()

	srv := &http.Server{
		Addr:              *listen,
		Handler:           h,
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       120 * time.Second,
		MaxHeaderBytes:    64 << 10,
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	errc := make(chan error, 1)
	go func() {
		log.Info("wsd serving", "version", version, "dir", *dir, "listen", *listen)
		errc <- srv.ListenAndServe()
	}()

	select {
	case err := <-errc:
		if !errors.Is(err, http.ErrServerClosed) {
			log.Error("server stopped", "err", err)
			return 1
		}
	case <-ctx.Done():
		log.Info("shutting down")
		shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		if err := srv.Shutdown(shutdownCtx); err != nil {
			log.Error("shutdown", "err", err)
			return 1
		}
	}
	return 0
}

// validate checks each space folder and prints one line per folder plus one
// line per problem. Exit code 1 if any folder has a problem.
func validate(args []string, stdout, stderr io.Writer) int {
	if len(args) == 0 {
		fmt.Fprintln(stderr, "wsd validate: give at least one space folder")
		return 2
	}
	code := 0
	for _, dir := range args {
		rep, err := space.Validate(dir)
		if err != nil {
			fmt.Fprintf(stderr, "FAIL %s: %v\n", dir, err)
			code = 1
			continue
		}
		if !rep.OK() {
			fmt.Fprintf(stderr, "FAIL %s\n", dir)
			for _, p := range rep.Problems {
				fmt.Fprintf(stderr, "  - %s\n", p)
			}
			code = 1
			continue
		}
		fmt.Fprintf(stdout, "ok   %s: %q, scene %d bytes\n", dir, rep.Manifest.Title, rep.SceneBytes)
	}
	return code
}
