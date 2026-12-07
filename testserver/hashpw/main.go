// hashpw: print a bcrypt hash (cost 4, as mobius's own accounts use) of argv[1].
package main

import (
	"fmt"
	"os"

	"golang.org/x/crypto/bcrypt"
)

func main() {
	h, err := bcrypt.GenerateFromPassword([]byte(os.Args[1]), 4)
	if err != nil {
		panic(err)
	}
	fmt.Println(string(h))
}
