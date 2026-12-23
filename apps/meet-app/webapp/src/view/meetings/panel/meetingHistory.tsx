// Copyright (c) 2025 WSO2 LLC. (https://www.wso2.com).
//
// WSO2 LLC. licenses this file to you under the Apache License,
// Version 2.0 (the "License"); you may not use this file except
// in compliance with the License.
// You may obtain a copy of the License at
//
// http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing,
// software distributed under the License is distributed on an
// "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY
// KIND, either express or implied.  See the License for the
// specific language governing permissions and limitations
// under the License.

import {
  Box,
  Button,
  Dialog,
  Tooltip,
  Backdrop,
  TextField,
  IconButton,
  Typography,
  DialogTitle,
  DialogActions,
  DialogContent,
  CircularProgress,
  SelectChangeEvent,
} from "@mui/material";
import { DropdownOption, State } from "@/types/types";
import { ChangeEvent, useEffect, useMemo, useState, useCallback } from "react";
import { ConfirmationType } from "@/types/types";
import { DataGrid, GridColDef } from "@mui/x-data-grid";
import ErrorHandler from "@component/common/ErrorHandler";
import { useAppDispatch, useAppSelector } from "@slices/store";
import { useConfirmationModalContext } from "@context/DialogContext";
import {
  Loop,
  RemoveCircleOutline,
  Delete,
  Visibility,
  CheckCircle,
  DeleteForever,
  Search,
} from "@mui/icons-material";
import {
  fetchMeetings,
  deleteMeeting,
  fetchAttachments,
} from "@slices/meetingSlice/meeting";
import { fetchRegions } from "@root/src/slices/regionsSlice/regions";
import Dropdown from "@root/src/component/ui/Dropdown";
import RadioGroup from "@mui/material/RadioGroup";
import StyledRadio from "@root/src/component/ui/StyledRadio";
import Chip from "@mui/material/Chip";
import Stack from "@mui/material/Stack";
import { Role } from "@root/src/slices/authSlice/auth";

interface Attachment {
  title: string;
  fileId: string;
  fileUrl: string;
  iconLink: string;
  mimeType: string;
}

const formatDateTime = (dateTimeStr: string) => {
  const utcDate = new Date(dateTimeStr + " UTC");
  const day = String(utcDate.getDate()).padStart(2, "0");
  const month = String(utcDate.getMonth() + 1).padStart(2, "0");
  const year = utcDate.getFullYear();
  const hours = String(utcDate.getHours()).padStart(2, "0");
  const minutes = String(utcDate.getMinutes()).padStart(2, "0");
  return `${day}/${month}/${year}, ${hours}:${minutes}`;
};

const formatDateForInput = (date: Date) => {
  return date.toLocaleDateString("en-CA");
};

const formatForAPI = (dateStr: string) => {
  return new Date(dateStr).toISOString();
};

function MeetingHistory() {
  const dispatch = useAppDispatch();
  const meeting = useAppSelector((state) => state.meeting);
  const regions = useAppSelector((state) => state.region);
  const privileges = useAppSelector((state) => state.auth);
  const totalMeetings = meeting.meetings?.count || 0;
  const [page, setPage] = useState(0);
  const [pageSize, setPageSize] = useState(10);
  const dialogContext = useConfirmationModalContext();
  const [loadingDelete, setLoadingDelete] = useState(false);
  const [loadingAttachments, setLoadingAttachments] = useState(false);
  const [attachments, setAttachments] = useState<Attachment[]>([]);
  const [openAttachmentDialog, setOpenAttachmentDialog] = useState(false);
  const [searchQuery, setSearchQuery] = useState<string>("");
  const [filteredSearchQuery, setFilteredSearchQuery] = useState<string | null>(
    null,
  );
  const [regionOption, setRegionRangeOption] = useState<string>("All");
  const [meetingType, setMeetingType] = useState("Past");
  const [endDate, setEndDate] = useState(() => formatDateForInput(new Date()));
  const handleRadioButtonChange = (event: ChangeEvent<HTMLInputElement>) => {
    const selectedValue = event.target.value;
    setMeetingType(selectedValue);
    if (selectedValue === "Past") {
      setEndDate(formatDateForInput(new Date()));
    }
  };
  useEffect(() => {
    const params: any = {
      searchString: filteredSearchQuery,
      limit: pageSize,
      offset: page * pageSize,
    };

    if (regionOption !== "All") {
      params.region = regionOption;
    }
    if (meetingType === "Past") {
      params.endTime = formatForAPI(endDate);
    }

    dispatch(fetchMeetings(params));
  }, [
    dispatch,
    filteredSearchQuery,
    page,
    pageSize,
    regionOption,
    meetingType,
    endDate,
  ]);

  useEffect(() => {
    if (regions.state === State.idle) {
      dispatch(fetchRegions());
    }
  }, [dispatch, regions.state]);

  const regionsOption: DropdownOption[] = useMemo(() => {
    const fetchedRegions = regions.regions?.regions ?? [];

    const dynamicOptions = fetchedRegions.map((region) => ({
      value: region,
      label: region,
    }));

    return [{ value: "All", label: "All" }, ...dynamicOptions];
  }, [regions.regions?.regions]);

  const handleRegionChange = (event: SelectChangeEvent) => {
    setRegionRangeOption(event.target.value);
  };
  const handleDeleteMeeting = useCallback(
    (meetingId: number, meetingTitle: string) => {
      dialogContext.showConfirmation(
        "Confirm Deletion",
        <Box>
          <>
            <Typography variant="body1">
              <strong>
                Are you sure you want to delete the meeting <br />
              </strong>{" "}
              {`${meetingTitle} ?`}
            </Typography>
          </>
        </Box>,
        ConfirmationType.accept,
        async () => {
          setLoadingDelete(true);
          try {
            await dispatch(deleteMeeting(meetingId)).unwrap();
            const currentItemsCount = meeting.meetings?.meetings?.length ?? 0;
            const isLastItemOnPage = currentItemsCount === 1 && page > 0;
            const newPage = isLastItemOnPage ? page - 1 : page;

            if (isLastItemOnPage) {
              setPage(newPage);
            }

            const params: any = {
              searchString: filteredSearchQuery,
              limit: pageSize,
              offset: newPage * pageSize,
            };

            if (regionOption !== "All") {
              params.region = regionOption;
            }
            if (meetingType === "Past") {
              params.endTime = formatForAPI(endDate);
            }
            dispatch(fetchMeetings(params));
          } finally {
            setLoadingDelete(false);
          }
        },
        "Yes",
        "No",
      );
    },
    [
      dispatch,
      dialogContext,
      filteredSearchQuery,
      pageSize,
      page,
      regionOption,
      meetingType,
      endDate,
      meeting.meetings?.meetings?.length,
    ],
  );

  const handleViewAttachments = useCallback(
    async (meetingId: number) => {
      setLoadingAttachments(true);
      try {
        const data = await dispatch(fetchAttachments(meetingId)).unwrap();
        setAttachments(data.attachments ?? []);
        setOpenAttachmentDialog(true);
      } finally {
        setLoadingAttachments(false);
      }
    },
    [dispatch],
  );

  const handleCloseAttachmentDialog = () => {
    setOpenAttachmentDialog(false);
    setAttachments([]);
  };

  const columns: GridColDef[] = useMemo(() => {
    const baseColumns: GridColDef[] = [
      {
        field: "title",
        headerName: "Title",
        minWidth: 300,
        flex: 5,
        renderCell: (params) => {
          const title = params.value;
          const isUpcoming = params.row.timeStatus === "UPCOMING";
          return (
            <Stack
              direction="row"
              spacing={1}
              alignItems="center"
              sx={{ height: "100%" }}
            >
              <Typography variant="body2" noWrap>
                {title}
              </Typography>
              {isUpcoming && (
                <Chip
                  label="Upcoming"
                  size="small"
                  color="primary"
                  sx={{ height: 20, fontSize: "0.65rem" }}
                />
              )}
            </Stack>
          );
        },
      },
      {
        field: "meetingStatus",
        headerName: "Status",
        minWidth: 100,
        flex: 1,
        headerAlign: "center",
        align: "center",
        disableColumnMenu: true,
        renderCell: (params) => {
          const status = params.value;
          return (
            <Tooltip title={status === "ACTIVE" ? "Active" : "Cancelled"} arrow>
              <Box
                sx={{
                  display: "flex",
                  alignItems: "center",
                  justifyContent: "center",
                  height: "100%",
                }}
              >
                {status === "ACTIVE" ? (
                  <CheckCircle color="success" />
                ) : (
                  <Delete color="disabled" />
                )}
              </Box>
            </Tooltip>
          );
        },
      },
      {
        field: "isRecurring",
        headerName: "Recurring",
        minWidth: 100,
        flex: 1,
        headerAlign: "center",
        align: "center",
        disableColumnMenu: true,
        renderCell: (params) => {
          const recurring = Boolean(params.value);
          return (
            <Tooltip
              title={recurring ? "Recurring series" : "One-off meeting"}
              arrow
            >
              <Box
                sx={{
                  display: "flex",
                  alignItems: "center",
                  justifyContent: "center",
                  height: "100%",
                }}
              >
                {recurring ? (
                  <Loop color="info" />
                ) : (
                  <RemoveCircleOutline color="disabled" />
                )}
              </Box>
            </Tooltip>
          );
        },
      },
      {
        field: "host",
        headerName: "Host",
        minWidth: 120,
        flex: 2,
      },
      {
        field: "internalParticipants",
        headerName: "Choreo Labs Participants",
        minWidth: 200,
        flex: 4,
      },
      {
        field: "startTime",
        headerName: "Start Time",
        minWidth: 120,
        flex: 1,
        renderCell: (params) => formatDateTime(params.value),
      },
      {
        field: "endTime",
        headerName: "End Time",
        minWidth: 120,
        flex: 1,
        renderCell: (params) => formatDateTime(params.value),
      },
      {
        field: "attachments",
        headerName: "Attachments",
        minWidth: 100,
        flex: 1,
        headerAlign: "center",
        align: "center",
        disableColumnMenu: true,
        renderCell: (params) => {
          return (
            <>
              <Tooltip title="View Attachments" arrow>
                <IconButton
                  color="info"
                  onClick={() => handleViewAttachments(params.row.meetingId)}
                  sx={{
                    backgroundColor: (theme) => theme.palette.info.main,
                    borderRadius: 2,
                    width: 25,
                    height: 25,
                    border: (theme) => `2px solid ${theme.palette.info.dark}`,
                    boxShadow: (theme) =>
                      `0 2px 4px ${theme.palette.info.dark}30`,
                    "&:hover": {
                      backgroundColor: (theme) => theme.palette.info.dark,
                      transform: "translateY(-1px)",
                      boxShadow: (theme) =>
                        `0 4px 8px ${theme.palette.info.dark}40`,
                    },
                    "&:active": {
                      transform: "translateY(0px)",
                      boxShadow: (theme) =>
                        `0 1px 2px ${theme.palette.info.dark}60`,
                    },
                    "& .MuiSvgIcon-root": {
                      color: (theme) => theme.palette.info.contrastText,
                      fontSize: "1.1rem",
                    },
                    transition: "all 0.2s ease-in-out",
                  }}
                >
                  <Visibility />
                </IconButton>
              </Tooltip>
            </>
          );
        },
      },
    ];
    if (meetingType === "All") {
      baseColumns.push({
        field: "delete",
        headerName: "Delete",
        minWidth: 90,
        flex: 1,
        headerAlign: "center",
        align: "center",
        disableColumnMenu: true,
        renderCell: (params) => {
          const isCancelled: boolean = params.row.meetingStatus === "CANCELLED";
          const isPast: boolean = params.row.timeStatus === "PAST";
          const host: string = params.row.host;
          const canDelete =
            !isCancelled &&
            !isPast &&
            (privileges.roles.includes(Role.ADMIN) ||
              privileges.userInfo?.email === host);
          return (
            <Tooltip
              title={
                canDelete
                  ? "Delete Meeting"
                  : "You do not have permission to delete this meeting"
              }
              arrow
            >
              <span>
                <IconButton
                  color="error"
                  disabled={!canDelete}
                  onClick={() => {
                    if (canDelete) {
                      handleDeleteMeeting(
                        params.row.meetingId,
                        params.row.title,
                      );
                    }
                  }}
                  sx={{
                    backgroundColor: (theme) =>
                      canDelete
                        ? theme.palette.error.main
                        : theme.palette.action.disabledBackground,
                    borderRadius: 2,
                    width: 25,
                    height: 25,
                    border: (theme) =>
                      `2px solid ${
                        canDelete
                          ? theme.palette.error.dark
                          : theme.palette.action.disabled
                      }`,
                    boxShadow: (theme) =>
                      canDelete
                        ? `0 2px 4px ${theme.palette.error.dark}30`
                        : "none",
                    "&:hover": {
                      backgroundColor: (theme) =>
                        canDelete
                          ? theme.palette.error.dark
                          : theme.palette.action.disabledBackground,
                      transform: canDelete ? "translateY(-1px)" : "none",
                      boxShadow: (theme) =>
                        canDelete
                          ? `0 4px 8px ${theme.palette.error.dark}40`
                          : "none",
                    },
                    "&:active": {
                      transform: "translateY(0px)",
                      boxShadow: (theme) =>
                        canDelete
                          ? `0 1px 2px ${theme.palette.error.dark}60`
                          : "none",
                    },
                    "& .MuiSvgIcon-root": {
                      color: (theme) =>
                        canDelete
                          ? theme.palette.error.contrastText
                          : theme.palette.action.disabled,
                      fontSize: "1.1rem",
                    },
                    transition: "all 0.2s ease-in-out",
                  }}
                >
                  <DeleteForever />
                </IconButton>
              </span>
            </Tooltip>
          );
        },
      });
    }
    return baseColumns;
  }, [meetingType, privileges, handleDeleteMeeting, handleViewAttachments]);

  const meetingList = meeting.meetings?.meetings ?? [];

  return (
    <Box>
      <Box
        sx={{
          display: "flex",
          justifyContent: "flex-end",
          alignItems: "flex-start",
          px: 2,
          pt: 1.5,
          pb: 1,
        }}
      >
        <RadioGroup
          row
          name="use-radio-group"
          defaultValue="Past"
          onChange={handleRadioButtonChange}
        >
          <StyledRadio value="Past" label="Past Meetings" />
          <StyledRadio value="All" label="All Meetings" />
        </RadioGroup>
        <Dropdown
          label="Region"
          value={regionOption}
          options={regionsOption}
          onChange={handleRegionChange}
          isLoading={regions.state === State.loading}
          size="small"
        />
        <TextField
          label="Search by Title"
          size="small"
          value={searchQuery}
          onChange={(e) => setSearchQuery(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === "Enter") {
              setFilteredSearchQuery(searchQuery);
              setPage(0);
            }
          }}
          autoCorrect="off"
          autoCapitalize="none"
          spellCheck={false}
          sx={{
            width: 300,
            ml: 2,
            "& .MuiInputBase-root": {
              paddingRight: 0,
            },
          }}
          InputProps={{
            endAdornment: (
              <IconButton
                onClick={() => {
                  setFilteredSearchQuery(searchQuery);
                  setPage(0);
                }}
                sx={{
                  justifyContent: "center",
                  borderRadius: 0,
                }}
              >
                <Search />
              </IconButton>
            ),
          }}
        />
      </Box>
      {meeting.state === State.loading ? (
        <Box
          sx={{
            display: "flex",
            flexDirection: "column",
            alignItems: "center",
            py: 4,
          }}
        >
          <CircularProgress />
          <Typography mt={2} color="textSecondary" component="div">
            Loading meetings, please wait...
          </Typography>
        </Box>
      ) : meeting.state === State.failed ? (
        <ErrorHandler message="Failed to fetch meetings." />
      ) : meeting.state === State.success ? (
        meetingList.length === 0 ? (
          <ErrorHandler message="No Meetings Found." />
        ) : (
          <Box
            sx={{
              display: "grid",
              gridTemplateColumns: "1fr",
              paddingX: 2,
            }}
          >
            <DataGrid
              pagination
              columns={columns}
              rows={meetingList}
              rowCount={totalMeetings}
              paginationMode="server"
              pageSizeOptions={[5, 10, 20]}
              rowHeight={47}
              columnHeaderHeight={48}
              getRowId={(row) => row.meetingId}
              disableRowSelectionOnClick
              paginationModel={{ pageSize, page }}
              onPaginationModelChange={(model) => {
                setPageSize(model.pageSize);
                setPage(model.page);
              }}
              sx={{
                border: 0,
                width: "100%",
              }}
            />
          </Box>
        )
      ) : null}

      <Backdrop
        open={loadingAttachments || loadingDelete}
        sx={{
          color: "#fff",
          zIndex: (theme) => theme.zIndex.drawer + 1,
          backdropFilter: "blur(4px)",
        }}
      >
        <CircularProgress color="inherit" />
      </Backdrop>
      <Dialog open={openAttachmentDialog} onClose={handleCloseAttachmentDialog}>
        <DialogTitle>Attachments</DialogTitle>
        <DialogContent>
          {attachments.length === 0 ? (
            <Typography component="div">No attachments found.</Typography>
          ) : (
            <Box>
              {attachments.map((attachment, index) => (
                <Box
                  key={index}
                  sx={{ display: "flex", alignItems: "center", mb: 1 }}
                >
                  <img
                    src={attachment.iconLink}
                    alt={attachment.title}
                    style={{ width: 24, height: 24, marginRight: 8 }}
                  />
                  <Button
                    onClick={() => window.open(attachment.fileUrl, "_blank")}
                    sx={{
                      textDecoration: "underline",
                      color: "primary.main",
                    }}
                  >
                    {attachment.title}
                  </Button>
                </Box>
              ))}
            </Box>
          )}
        </DialogContent>
        <DialogActions>
          <Button onClick={handleCloseAttachmentDialog} color="primary">
            Close
          </Button>
        </DialogActions>
      </Dialog>
    </Box>
  );
}

export default MeetingHistory;
