### TSR popup

This is a TSR program that toggles a popup on right shift. The popup shows register values and an arbitrary string that the user supplies at startup. There are options for changing the popup style and background color as well.

![An example of the popup](images/popup.png)

#### Controls:
Use **right shift** to toggle the popup on and off. While the popup is active, it blocks all keystrokes not related to itself. When the popup is on, press:
- w/a/s/d to move it one character in a direction
- +/- to change border styles. There is single borders, double borders, ascii borders (-, |, +) and a custom style that is read from command line
- shift + +/- to change background colors

#### Command line
The program accepts two arguments: six characters of a custom border style and a text to be shown at the top of the popup:

The six characters are: horizontal bar, vertical bar, and four corners. For example, if the call is:
```
> driver.com 123456 meow
```
Then the custom style would look like this:
![A custom border style example](images/custom.png)

The text argument allow spaces (like in the first picture)

#### Compiling
To build the program, run these commands in the DOS console:
```console
> tasm /la driver.asm
> tlink /t driver.obj
> driver.com # driver.com is the resulting TSR
```

