// Command image-gateway opens Delight's sealed image requests for a short list of test images.
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"os/signal"
	"syscall"

	"delight/imagegateway/internal/gateway"
)

const usage = `usage: image-gateway COMMAND -config FILE

  init                     create the claim store
  keygen -id N -out FILE   create a private key bound to that store
  check                    validate everything without opening a port
  export -relay URL        print the public file for the Mac preview
  serve                    run until SIGTERM
  pause | resume           stop or restart every copy that shares the store
`

func main() {
	if err := run(os.Args[1:]); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func run(arguments []string) error {
	if len(arguments) == 0 {
		return errors.New(usage)
	}
	if os.Geteuid() == 0 {
		return errors.New("run the gateway as an account without root access")
	}
	// A crash must not write opened requests to disk.
	if err := syscall.Setrlimit(syscall.RLIMIT_CORE, &syscall.Rlimit{}); err != nil {
		return fmt.Errorf("turn off core dumps: %w", err)
	}
	command := arguments[0]
	flags := flag.NewFlagSet("", flag.ContinueOnError)
	flags.SetOutput(io.Discard) // It would repeat the arguments.
	config := flags.String("config", "", "configuration file")
	id := flags.Uint("id", 0, "key identifier from 1 to 255")
	output := flags.String("out", "", "new private key file")
	relay := flags.String("relay", "", "address readers post to")
	if err := flags.Parse(arguments[1:]); errors.Is(err, flag.ErrHelp) {
		return errors.New(usage)
	} else if err != nil {
		return errors.New("an option is unknown, has no value or has one of the wrong kind\n\n" + usage)
	}
	if *config == "" || flags.NArg() > 0 {
		return errors.New(usage)
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	switch command {
	case "init":
		return gateway.Init(*config)
	case "keygen":
		if *id < 1 || *id > 255 || *output == "" {
			return errors.New("keygen needs -id from 1 to 255 and -out")
		}
		return gateway.NewKey(*config, *output, byte(*id))
	case "check":
		summary, err := gateway.Check(ctx, *config)
		if err == nil {
			fmt.Println(summary)
		}
		return err
	case "export":
		encoded, err := gateway.ExportKey(*config, *relay)
		if err != nil {
			return err
		}
		_, err = os.Stdout.Write(encoded)
		return err
	case "serve":
		return gateway.Serve(ctx, *config, os.Stdout)
	case "pause", "resume":
		return gateway.SetPaused(ctx, *config, command == "pause")
	}
	return errors.New(usage)
}
