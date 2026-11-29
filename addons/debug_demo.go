package main

import (
	"bufio"
	"fmt"
	"os"
	"strings"
)

func add(total int, number int) int {
	sum := total + number
	return sum
}

func main() {
	fmt.Println("Go debug test")
	fmt.Print("Your name: ")
	name, _ := bufio.NewReader(os.Stdin).ReadString('\n')
	name = strings.TrimSpace(name)
	numbers := []int{1, 2, 3}
	total := 0
	for _, number := range numbers {
		total = add(total, number)
	}
	fmt.Println("Welcome, " + name + ". Total is", total)
}
