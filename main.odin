package main

import "core:fmt"
import "base:runtime"
import "vendor:curl"
import sdl "vendor:sdl2"
import im "lib/imgui"

import "lib/imgui/imgui_impl_sdl2"
import "lib/imgui/imgui_impl_opengl3"

import "core:log"
import "core:encoding/json"
import "core:strings"
import "base:intrinsics"
import "core:sync"
import "core:thread"
import "core:time"

import gl "vendor:OpenGL"
import "core:os/os2"

DISABLE_DOCKING :: #config(DISABLE_DOCKING, true)


// TODO: im already fetching all the services when i fetch the "stacks", so i can use that for listing the services
// instead of fetching them again
FetchServiceCommand :: struct {
    labels: []string,
    stack: string,
}

FetchTasksCommand :: struct {
    serviceNames: []string,
}

FetchStacksCommand :: struct {}

Command :: union {
    FetchServiceCommand,
    FetchTasksCommand,
    FetchStacksCommand,
}





// TODO: For now only fetching all services at the start maybe good idea to update/sync on background every N seconds.
AppState :: struct {
    mutex: sync.Mutex,
    commandQueue: [dynamic]Command,
    services: []Service,
    stacks: []string,
    stack_selected_idx: int,
    stack_selected_services: []Service,
    tasks_by_service: map[string][dynamic]Task,

    command_palette_open: bool,
}


did_acquire :: proc(m: ^b64) -> (acquired: bool) {
    res, ok := intrinsics.atomic_compare_exchange_strong(m, false, true)
    return ok && res == false
}


worker_proc :: proc(state: ^AppState) {

    curl_res := curl.global_init(curl.GLOBAL_ALL)
    log.assertf(curl_res == .E_OK, "Curl initialisation failed: {}", curl_res)
    defer curl.global_cleanup()

    for {

        if len(state.commandQueue) == 0 {
            time.sleep(time.Millisecond * 10)
        }


        for cmd in state.commandQueue {
            #partial switch v in cmd {
                case FetchStacksCommand:
                    services, stacks := fetch_stacks()
                    sync.mutex_lock(&state.mutex)
                    state.stacks = stacks
                    state.services = services
                case FetchServiceCommand:

                    // sync.mutex_lock(&state.mutex)
                    // state.stack_selected_services = services[:]
                case FetchTasksCommand:
                    fetch_service_tasks(state, v.serviceNames)

                case:
                    mes := fmt.tprintf("todo: %v\n", cmd)
                    assert(false, mes)
            }

            sync.mutex_unlock(&state.mutex)
        }

        clear(&state.commandQueue)

    }

}


main :: proc() {

    // curl_res := curl.global_init(curl.GLOBAL_ALL)
    // log.assertf(curl_res == .E_OK, "Curl initialisation failed: {}", curl_res)
    // defer curl.global_cleanup()

    state := AppState {}
    state.stack_selected_idx = -1;
    state.tasks_by_service = make(map[string][dynamic]Task)


    thread.create_and_start_with_poly_data(&state, worker_proc)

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
    item_selected_idx := 0

    append(&state.commandQueue, FetchStacksCommand{})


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

            if im.BeginListBox("##services", {viewport.Size.x - 10, viewport.Size.y/2}) {

                if sync.mutex_try_lock(&state.mutex) {
                    for stack, i in state.stacks {
                        is_selected := state.stack_selected_idx == i

                        if im.Selectable(strings.clone_to_cstring(stack), is_selected) {
                            state.stack_selected_idx = i
                            services := [dynamic]Service{}

                            for service in state.services {
                                if service.Spec.Labels["com.docker.stack.namespace"] == stack {
                                    append(&services, service)
                                }
                            }

                            serviceNames := [dynamic]string{}

                            for service in services {
                                append(&serviceNames, service.Spec.Name)
                            }

                            append(&state.commandQueue, FetchTasksCommand{
                                serviceNames = serviceNames[:],
                            })


                            state.stack_selected_services = services[:]

                        }

                        if is_selected {
                            im.SetItemDefaultFocus()
                        }
                    }

                    sync.mutex_unlock(&state.mutex)
                }

                im.EndListBox()
            }

            im.Separator()

            for service, i in state.stack_selected_services {
                im.PushIDInt(i32(i))
                if im.TreeNode(strings.clone_to_cstring(service.Spec.Name)) {

                    if im.BeginTable("tasks", 4) {
                        im.TableSetupColumn("Name");
                        im.TableSetupColumn("State");
                        im.TableSetupColumn("Time");
                        im.TableSetupColumn("Error");
                        im.TableHeadersRow();


                        for task, row in service.tasks {
                            im.TableNextRow()


                            im.TableSetColumnIndex(0)
                            //im.TextUnformatted(strings.clone_to_cstring(service.Spec.Name))
                            label := fmt.ctprintf("%s##%d", service.Spec.Name, row)
                            if im.Button(label) {
                                launch_kitty(service.Spec.Name)
                            }
                            im.TableSetColumnIndex(1)
                            im.TextUnformatted(strings.clone_to_cstring(task.Status.State))
                            im.TableSetColumnIndex(2)
                            im.TextUnformatted(strings.clone_to_cstring(task.Status.Timestamp))
                            im.TableSetColumnIndex(3)
                            im.TextUnformatted(strings.clone_to_cstring(task.Status.Err))


                        }



                        im.EndTable()
                    }

                    im.TreePop()
                }

                im.PopID()
            }

            if im.Button("TEST") {
                fmt.printf("tasks: %v\n", state.tasks_by_service)
            }





        }
        im.End()


        im.PushStyleColor(.ModalWindowDimBg, 0);

        center := im.Viewport_GetCenter(im.GetMainViewport())
        im.SetNextWindowPos(center, .Appearing, {0.5, 0.5})

        vp := im.GetMainViewport()


        modal_size := vp.Size * 0.6

        im.SetNextWindowSize(vp.Size * 0.6)

        if im.BeginPopupModal("CommandPalette", &state.command_palette_open, {.AlwaysAutoResize}) {

            search_buf: [128]u8

            im.SetKeyboardFocusHere()
            im.PushItemWidth(modal_size.x - 20)
            im.InputText("##search", cstring(raw_data(&search_buf)), len(search_buf))

            if im.IsKeyPressed(.Escape) {
                im.CloseCurrentPopup()
                state.command_palette_open = false
            }

            im.EndPopup()
        }
        im.PopStyleColor()

        if im.IsKeyPressed(.P) && im.GetIO().KeyCtrl {
            fmt.println("CTRL-P")

            im.OpenPopup("CommandPalette", im.PopupFlags_None)
            state.command_palette_open = true

        }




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


launch_kitty :: proc(serviceName: string) {

    cenv, err := os2.environ(context.temp_allocator)

    if err != nil {
        log.fatal(err)
    }

    my_env := [dynamic]string{}

    append(&my_env, ..cenv)
    append(&my_env, "DOCKER_HOST=ssh://192.168.111.55")

    desc := os2.Process_Desc{
        command = []string{"kitty", "--hold", "/home/fganga/dex.sh", serviceName},
        env = my_env[:],
        //command = []string{"kitty"}
        //stdin = os2.stdin,
        //stdout = os2.stdout,
    }

    process, errp := os2.process_start(desc)

    if errp != nil {
        log.fatal(err)
    }
}

