fn add(total: i32, number: i32) -> i32 {
    let sum = total + number;
    println!("  {} + {} = {}", total, number, sum);
    sum
}

fn main() {
    use std::io::Write;
    println!("Rust debug test");
    print!("Your name: ");
    std::io::stdout().flush().unwrap();
    let mut name = String::new();
    std::io::stdin().read_line(&mut name).unwrap();
    let numbers = vec![1, 2, 3];
    let mut total = 0;
    for number in &numbers {
        total = add(total, *number);
    }
    println!("Welcome, {}. Total is {}", name.trim(), total);
}
