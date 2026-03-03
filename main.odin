package main

import "core:fmt"
import "base:runtime"
import "vendor:curl"
import sdl "vendor:sdl2"
import im "lib/imgui"

import "lib/imgui/imgui_impl_sdl2"
import "lib/imgui/imgui_impl_sdlrenderer2"
import "lib/imgui/imgui_impl_opengl3"

import "core:log"
import "core:encoding/json"
import "core:strings"

import gl "vendor:OpenGL"

DISABLE_DOCKING :: #config(DISABLE_DOCKING, true)


Post :: struct {
    userId: int,
    id: int,
    title: string,
    body: string,
}

Todo :: struct {
  userId: int,
  id: int,
  title: string,
  completed: bool,
}




main :: proc() {

    curl_res := curl.global_init(curl.GLOBAL_ALL)
    log.assertf(curl_res == .E_OK, "Curl initialisation failed: {}", curl_res)
    defer curl.global_cleanup()


	assert(sdl.Init(sdl.INIT_EVERYTHING) == 0)
	defer sdl.Quit()

	sdl.GL_SetAttribute(.CONTEXT_FLAGS, i32(sdl.GLcontextFlag.FORWARD_COMPATIBLE_FLAG))
	sdl.GL_SetAttribute(.CONTEXT_PROFILE_MASK, i32(sdl.GLprofile.CORE))
	sdl.GL_SetAttribute(.CONTEXT_MAJOR_VERSION, 3)
	sdl.GL_SetAttribute(.CONTEXT_MINOR_VERSION, 2)

	window := sdl.CreateWindow(
		"Dear ImGui SDL2+OpenGl3 example",
		sdl.WINDOWPOS_CENTERED,
		sdl.WINDOWPOS_CENTERED,
		1280, 720,
		{.OPENGL, .RESIZABLE, .ALLOW_HIGHDPI})
	assert(window != nil)
	defer sdl.DestroyWindow(window)

	gl_ctx := sdl.GL_CreateContext(window)
	defer sdl.GL_DeleteContext(gl_ctx)

	sdl.GL_MakeCurrent(window, gl_ctx)
	sdl.GL_SetSwapInterval(1) // vsync

	gl.load_up_to(3, 2, proc(p: rawptr, name: cstring) {
		(cast(^rawptr)p)^ = sdl.GL_GetProcAddress(name)
	})

	im.CHECKVERSION()
	im.CreateContext()
	defer im.DestroyContext()
	io := im.GetIO()
	io.ConfigFlags += {.NavEnableKeyboard, .NavEnableGamepad}
	when !DISABLE_DOCKING {
		io.ConfigFlags += {.DockingEnable}
		io.ConfigFlags += {.ViewportsEnable}

		style := im.GetStyle()
		style.WindowRounding = 0
		style.Colors[im.Col.WindowBg].w =1
	}

	im.StyleColorsDark()

	imgui_impl_sdl2.InitForOpenGL(window, gl_ctx)
	defer imgui_impl_sdl2.Shutdown()
	imgui_impl_opengl3.Init(nil)
	defer imgui_impl_opengl3.Shutdown()

    //-----------data
    initialized := false
    stacks: []string
    item_selected_idx := 0

    tasks := []Task{}

    //------------------

	running := true
	for running {
		e: sdl.Event
		for sdl.PollEvent(&e) {
			imgui_impl_sdl2.ProcessEvent(&e)

			#partial switch e.type {
			case .QUIT: running = false
			}
		}

		imgui_impl_opengl3.NewFrame()
		imgui_impl_sdl2.NewFrame()
		im.NewFrame()

		//im.ShowDemoWindow(nil)

        viewport := im.GetMainViewport()
        im.SetNextWindowPos({0,0})
        im.SetNextWindowSize(viewport.Size)

        if im.Begin("test", nil, {.NoTitleBar, .NoResize, .NoMove, .NoSavedSettings}) {

            if !initialized {
                stacks = fetch_stacks()
                initialized = true
            }

            im.BeginListBox("services", {viewport.Size.x - 10, viewport.Size.y/2})

            for stack, i in stacks {
                is_selected := item_selected_idx == i

                if im.Selectable(strings.clone_to_cstring(stack), is_selected) {
                    item_selected_idx = i



                }

                if is_selected {
                    im.SetItemDefaultFocus()
                }
            }

            im.EndListBox()
            im.Separator()

            //im.BeginTable("tasks", )



        }
        im.End()

		im.Render()

		gl.Viewport(0, 0, i32(io.DisplaySize.x), i32(io.DisplaySize.y))
		gl.ClearColor(0, 0, 0, 1)
		gl.Clear(gl.COLOR_BUFFER_BIT)
		imgui_impl_opengl3.RenderDrawData(im.GetDrawData())

		when !DISABLE_DOCKING {
			backup_current_window := sdl.GL_GetCurrentWindow()
			backup_current_context := sdl.GL_GetCurrentContext()
			im.UpdatePlatformWindows()
			im.RenderPlatformWindowsDefault()
			sdl.GL_MakeCurrent(backup_current_window, backup_current_context);
		}

		sdl.GL_SwapWindow(window)
	}
}


main2 :: proc() {

    curl_res := curl.global_init(curl.GLOBAL_ALL)
    log.assertf(curl_res == .E_OK, "Curl initialisation failed: {}", curl_res)
    defer curl.global_cleanup()

    query := make(map[string]string)

    query["filters"] = `{"service":["data_web"]}`

    data := get_request("localhost:23750/tasks", query)
    
    tasks := [dynamic]Task{}
    
    err := json.unmarshal_any(data, &tasks)
    
    if err != nil {
        log.fatalf("error: %v\n", err)
    }
    
    
    fmt.printf("len_tasks=%d\n", len(tasks))







}
